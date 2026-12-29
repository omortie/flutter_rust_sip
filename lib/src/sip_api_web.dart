import 'dart:async';
import 'dart:developer' as developer;
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../rust/core/dart_types.dart';
import '../rust/core/types.dart';
import 'sip_api_interface.dart';
import 'web/jssip.dart';
import 'web/sip_web_support.dart';
import 'web/web_microphone.dart';

SipApi createSipApi() => WebSipApi();

/// SIP for browsers on JsSIP, which talks to the server over WebSocket and
/// sends the microphone with WebRTC. The server must accept SIP over
/// WebSocket at `/sip` on the address that serves the page.
class WebSipApi implements SipApi {
  static const _accountId = 1;

  final _callUpdates = StreamController<CallInfo>.broadcast();
  final _accountUpdates = StreamController<AccountInfo>.broadcast();
  final _calls = <int, _WebCall>{};
  final _microphone = WebMicrophone();
  JsSipUa? _agent;
  int _nextCallId = 1;

  @override
  Future<void> initialize() async {}

  @override
  void dispose() {}

  /// The browser needs no STUN server: calls reach the SIP server's media
  /// relay directly, and waiting for a distant STUN server can delay a call by
  /// tens of seconds, so [stunSrv] is ignored.
  @override
  Future<int> initPjsua({
    required int localPort,
    required OnIncommingCall incomingCallStrategy,
    required String stunSrv,
  }) async {
    try {
      await loadJsSip();
    } catch (error) {
      throw PJSUAError.initializationError('$error');
    }
    return 0;
  }

  @override
  Future<int> accountSetup({
    required String uri,
    required String username,
    required String password,
  }) async {
    _agent?.stop();
    final agent = JsSipUa(
      {
            'sockets': [JsSipSocket(webSocketUrlFor(Uri.base))],
            'uri': 'sip:$username@$uri',
            'password': password,
            'register': true,
            'session_timers': false,
          }.jsify()!
          as JSObject,
    );
    agent.on(
      'registered',
      ((JSAny? _) {
        _accountUpdates.add(
          const AccountInfo(accId: _accountId, statusCode: 200),
        );
      }).toJS,
    );
    agent.on(
      'registrationFailed',
      ((JsSipRegistrationEvent event) {
        _accountUpdates.add(
          AccountInfo(
            accId: _accountId,
            statusCode: event.response?.statusCode ?? 0,
          ),
        );
      }).toJS,
    );
    // Horns do not call the application, so calls to it are refused.
    agent.on(
      'newRTCSession',
      ((JsSipNewSessionEvent event) {
        if (event.originator == 'remote') {
          event.session.terminate({'status_code': 486}.jsify() as JSObject);
        }
      }).toJS,
    );
    agent.start();
    _agent = agent;
    return _accountId;
  }

  @override
  Stream<CallInfo> registerCallStream() => _callUpdates.stream;

  @override
  Stream<AccountInfo> registerAccountStream() => _accountUpdates.stream;

  /// There is no native call to keep alive.
  @override
  Future<void> markCallAlive({required int callId}) async {}

  @override
  Future<int> makeCall({
    required String phoneNumber,
    required String domain,
  }) async {
    final agent = _agent;
    if (agent == null) {
      throw const PJSUAError.callCreationError('No SIP account is set up');
    }
    final web.MediaStream stream;
    try {
      stream = await _microphone.acquire();
    } catch (error) {
      throw PJSUAError.callCreationError('Microphone unavailable: $error');
    }
    final id = _nextCallId++;
    final target = phoneNumber.isEmpty
        ? 'sip:$domain'
        : 'sip:$phoneNumber@$domain';
    final call = _calls[id] = _WebCall(id, target);

    void report(String event) {
      final state = callStateFor(event);
      if (state != null) {
        _callUpdates.add(CallInfo(callId: id, callUrl: target, state: state));
      }
    }

    void finish(String event, String? cause) {
      if (_calls.remove(id) == null) return;
      if (event == 'failed') {
        developer.log('Call $id failed: $cause', name: 'flutter_rust_sip');
      }
      call.close();
      _microphone.release();
      report(event);
    }

    try {
      call.session = agent.call(
        target,
        {
              'mediaStream': stream,
              'pcConfig': {'iceServers': []},
              'rtcOfferConstraints': {'offerToReceiveAudio': true},
              'eventHandlers': {
                'peerconnection': ((JsSipPeerConnectionEvent event) {
                  call.play(event.peerconnection);
                }).toJS,
                'progress': ((JSAny? _) => report('progress')).toJS,
                'accepted': ((JSAny? _) => report('accepted')).toJS,
                'confirmed': ((JSAny? _) => report('confirmed')).toJS,
                'ended': ((JsSipEndEvent event) {
                  finish('ended', event.cause);
                }).toJS,
                'failed': ((JsSipEndEvent event) {
                  finish('failed', event.cause);
                }).toJS,
              },
            }.jsify()!
            as JSObject,
      );
    } catch (error) {
      _calls.remove(id);
      call.close();
      _microphone.release();
      throw PJSUAError.callCreationError('$error');
    }
    _callUpdates.add(
      CallInfo(callId: id, callUrl: target, state: const CallState.calling()),
    );
    return id;
  }

  @override
  Future<int> makeWavCall({
    required String phoneNumber,
    required String domain,
    required String path,
  }) async => throw UnsupportedError('Native WAV calls are unavailable on web');

  @override
  Future<void> hangupCall({required int callId}) async {
    final session = _calls[callId]?.session;
    if (session == null) {
      throw PJSUAError.callStatusUpdateError('Call $callId was not found');
    }
    session.terminate();
  }

  @override
  Future<void> setMicrophoneGain({required double gain}) async {
    if (!gain.isFinite || gain < 0 || gain > 4) {
      throw const PJSUAError.inputValueError(
        'Microphone gain must be finite and between 0 and 4',
      );
    }
    _microphone.setGain(gain);
  }

  @override
  Future<double> getMicrophoneGain() async => _microphone.gain;

  @override
  Future<double> getMicrophoneLevel() async => _microphone.inputLevel;

  @override
  Future<int> destroyPjsua() async {
    for (final call in _calls.values.toList()) {
      call.session?.terminate();
    }
    _agent?.stop();
    _agent = null;
    return 0;
  }
}

/// One call, with the element that plays what the other side sends.
class _WebCall {
  _WebCall(this.id, this.target);

  final int id;
  final String target;
  JsSipSession? session;
  web.HTMLAudioElement? _audio;

  void play(web.RTCPeerConnection connection) {
    connection.addEventListener(
      'track',
      ((web.RTCTrackEvent event) {
        final audio = _audio ??= web.HTMLAudioElement()..autoplay = true;
        if (audio.parentNode == null) web.document.body!.append(audio);
        audio.srcObject = event.streams.toDart.first;
      }).toJS,
    );
  }

  void close() {
    _audio?.remove();
    _audio = null;
  }
}

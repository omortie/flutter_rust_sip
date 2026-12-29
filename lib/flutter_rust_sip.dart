/// SIP registration, call events, and audio controls for Flutter.
///
/// Call [init] before [accountSetup], then wait for a successful registration
/// event from [registerAccountStream] before dialing with [makeCall]. Subscribe
/// to the event streams before starting operations to avoid missing updates.
/// Native platforms use PJSIP; browsers use JsSIP over WebSocket and WebRTC.
library;

import 'rust/core/dart_types.dart';
import 'rust/core/types.dart' show OnIncommingCall;
import 'sip_api.dart';

export 'rust/core/dart_types.dart';
export 'rust/core/types.dart' show OnIncommingCall;
export 'rust_lib.dart' show RustLib;
export 'sip_api.dart';

/// Loads the native Rust bridge; completes immediately on web.
///
/// This does not start the SIP stack or register an account. [init] also calls
/// this automatically on native platforms.
Future<void> initialize() => sipApi.initialize();

/// Starts the SIP stack and returns zero on success.
///
/// On native platforms, [localPort] is the local SIP transport port,
/// [incomingCallStrategy] selects how incoming calls are handled, and [stunSrv]
/// configures STUN. Failures complete the future with an error.
///
/// On web this loads the application's `jssip/jssip.min.js` asset. The native
/// settings are ignored, and incoming calls are refused. The SIP server must
/// accept WebSocket connections at `/sip` on the page's origin.
Future<int> init({
  int localPort = 5060,
  OnIncommingCall incomingCallStrategy = OnIncommingCall.autoAnswer,
  String stunSrv = "stun:stun.l.google.com:19302",
}) => sipApi.initPjsua(
  localPort: localPort,
  incomingCallStrategy: incomingCallStrategy,
  stunSrv: stunSrv,
);

/// Creates a SIP account and starts registration after [init] succeeds.
///
/// [uri] is the registrar host, optionally with a port, without a `sip:` prefix
/// (for example, `pbx.example.com:5060`). [username] and [password] are the SIP
/// credentials. Returns the local account ID, which does not mean registration
/// has succeeded: listen to [registerAccountStream] for status code 200.
Future<int> accountSetup({
  required String uri,
  required String username,
  required String password,
}) => sipApi.accountSetup(uri: uri, username: username, password: password);

/// Registers a stream of call state changes, including disconnection.
///
/// On native platforms there is one call event sink; register it once and use
/// `asBroadcastStream()` if several consumers need updates. Cancel subscriptions
/// when they are no longer needed.
Stream<CallInfo> registerCallStream() => sipApi.registerCallStream();

/// Registers a stream of account registration status updates.
///
/// Match `AccountInfo.accId` to the ID returned by [accountSetup]; status code
/// 200 indicates successful registration. Native platforms have one account
/// event sink, so register once and share the stream if needed.
Stream<AccountInfo> registerAccountStream() => sipApi.registerAccountStream();

/// Refreshes the local watchdog heartbeat for the outgoing [callId].
///
/// Call roughly once a second while a native outgoing call is active. Calls
/// without a heartbeat for more than five seconds are hung up automatically.
/// This does not send a SIP keepalive packet and has no effect on web.
Future<void> markCallAlive({required int callId}) =>
    sipApi.markCallAlive(callId: callId);

/// Dials `sip:phoneNumber@domain` using the microphone and returns a call ID.
///
/// Register an account first. [phoneNumber] is the destination user or extension
/// and [domain] is its SIP host, optionally with a port. Observe
/// [registerCallStream] for progress; returning an ID does not mean answered.
/// Keep native calls alive with [markCallAlive] until they disconnect.
/// On web, the first call requests microphone permission in a secure context.
Future<int> makeCall({required String phoneNumber, required String domain}) =>
    sipApi.makeCall(phoneNumber: phoneNumber, domain: domain);

/// Hangs up the call identified by [callId].
///
/// Use [registerCallStream] to observe the final disconnected state. An invalid
/// or already removed call ID can complete the future with an error.
Future<void> hangupCall({required int callId}) =>
    sipApi.hangupCall(callId: callId);

/// Shuts down SIP and returns zero on success, or completes with an error.
///
/// On web, terminates calls and stops the JsSIP agent. Stop heartbeat and meter
/// polling before shutdown, and cancel subscriptions when finished with them.
Future<int> destroyPjsua() => sipApi.destroyPjsua();

/// Sets microphone capture [gain] for all calls: 0 mutes and 1 is unchanged.
///
/// [gain] must be finite and between 0 and 4, inclusive; invalid values complete
/// with an error. On native platforms the SIP stack must be running. This
/// controls microphone input, not remote playback or prerecorded WAV audio.
Future<void> setMicrophoneGain({required double gain}) =>
    sipApi.setMicrophoneGain(gain: gain);

/// Returns the last microphone gain successfully set through this API.
///
/// Native initialization resets it to 1. Native calls require a running SIP
/// stack; changes made directly by external native code are not reflected.
Future<double> getMicrophoneGain() => sipApi.getMicrophoneGain();

/// Returns the microphone input level normalized to the range 0 to 1.
///
/// Poll during active call media, for example every 100 milliseconds, and stop
/// on disconnection. This measures capture input, not remote playback or proof
/// of delivery. Native platforms require a running SIP stack; web measures
/// input before gain and returns zero when no call uses the microphone.
Future<double> getMicrophoneLevel() => sipApi.getMicrophoneLevel();

import 'dart:async';

import 'package:flutter_rust_sip/flutter_rust_sip.dart' as frs;

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_sip/flutter_rust_sip.dart';
import 'package:flutter_rust_sip/rust/core/types.dart' show PJSUAError;
import 'package:rxdart/subjects.dart' as rx;

/// Manages a shared SIP stack, registration status, and active call updates.
///
/// Use [SIPService.init] to obtain the initialized singleton, then
/// [registerAccount] before [call] or [callWav]. The service refreshes native
/// outgoing call heartbeats once a second and tracks calls in [callIds].
class SIPService {
  /// Latest known state of each tracked call, keyed by local call ID.
  ///
  /// Disconnected calls are removed when their state update arrives.
  final Map<int, CallInfo> callIds = {};

  /// Shared call updates that replay the latest event to new listeners.
  late rx.BehaviorSubject<CallInfo> callStateBroadcast;

  /// Broadcast stream of call state changes used to maintain [callIds].
  late Stream<CallInfo> callStream;

  /// Broadcast stream of account registration status updates.
  late Stream<AccountInfo> accountStream;

  /// Initialization status: null before any attempt, true on success.
  ///
  /// False after initialization fails or [dispose] is called.
  static bool? initialized;
  static SIPService? _instance;

  /// Error text from the last failed initialization attempt, if any.
  static String? initializeErr;

  /// Local account ID, available after [registerAccount] succeeds.
  late int accountID;

  /// Registrar host and optional port saved by [registerAccount].
  late String registrarUri;

  /// Whether the latest account event matches [accountID] with status code 200.
  bool registered = false;

  /// Most recent error recorded by an account or call operation, if any.
  String? error;

  /// Attaches stream listeners to an already initialized SIP stack.
  ///
  /// Prefer [SIPService.init], which also initializes SIP and caches the service.
  SIPService() {
    // connect to update streams
    callStream = registerCallStream().asBroadcastStream();
    accountStream = registerAccountStream().asBroadcastStream();

    callStateBroadcast = rx.BehaviorSubject<CallInfo>();

    // analyze call stream changes so we can update the calls list
    callStream.listen((event) {
      switch (event.state) {
        // remove the disconnected call from call list
        case const CallState.disconnected():
          callIds.remove(event.callId);
        default:
          callIds[event.callId] = event;
      }

      if (!callStateBroadcast.isClosed) {
        callStateBroadcast.add(event);
      }
    });

    accountStream.listen((event) {
      // check for new account updates, if the account ID is ours and status code is 200, the registration succeeded
      registered = (event.accId == accountID && event.statusCode == 200);
    });

    Future.microtask(() async {
      while (initialized == true) {
        for (final call in callIds.values.toList()) {
          await markCallAlive(callId: call.callId);
          debugPrint('Pinging outgoing call ${call.callId} to keep alive...');
        }
        await Future.delayed(const Duration(seconds: 1));
      }
    });
  }

  /// Starts SIP and returns the shared service, reusing it if initialized.
  ///
  /// On native platforms [localPort] selects the SIP transport port,
  /// [incomingCallStrategy] defaults to ignoring incoming calls, and [stunSrv]
  /// configures STUN. Web ignores these settings and refuses incoming calls.
  ///
  /// A failed initialization is remembered; subsequent attempts complete with
  /// [initializeErr] instead of retrying. Disposal also prevents reinitializing
  /// through this method.
  static Future<SIPService> init({
    int localPort = 5060,
    OnIncommingCall incomingCallStrategy = OnIncommingCall.ignore,
    String stunSrv = 'stun.l.google.com:19302',
  }) async {
    if (initialized == false) {
      throw 'SIPService not initialized (err: $initializeErr)';
    }
    try {
      if (initialized == true && _instance != null) {
        // already initialized
        return _instance!;
      }
      final initResult = await frs.init(
        localPort: localPort,
        incomingCallStrategy: incomingCallStrategy,
        stunSrv: stunSrv,
      );
      if (initResult != 0) {
        // throw error
        throw 'Failed to initialize PJSUA with error code: $initResult';
      }

      final service = SIPService();
      initialized = true;
      _instance = service;

      return service;
    } catch (e) {
      // set initialized to false on error so we would not try again, that will crash the app
      initialized = false;
      initializeErr = e.toString();
      return Future.error(initializeErr.toString());
    }
  }

  /// Stops heartbeats, closes [callStateBroadcast], and shuts down SIP.
  ///
  /// Stop meter polling and cancel application stream subscriptions first.
  Future<void> dispose() async {
    initialized = false;
    await callStateBroadcast.close();
    await destroyPjsua();
    debugPrint('SIPService disposed');
  }

  /// Registers [username] and [password] at the registrar host [uri].
  ///
  /// [uri] may include a port and must omit `sip:`. Saves and returns [accountID]
  /// and stores [registrarUri]. The returned ID indicates account creation;
  /// observe [accountStream] or [registered] for registration success.
  Future<int> registerAccount({
    required String uri,
    required String username,
    required String password,
  }) async {
    try {
      if (initialized == false) {
        throw 'SIPService not initialized';
      }
      final accId = await accountSetup(
        uri: uri,
        username: username,
        password: password,
      );
      // save account ID so we check for its registration updates in account stream
      accountID = accId;
      debugPrint('Account registered with ID: $accId');

      registrarUri = uri;

      return accountID;
    } catch (e) {
      debugPrint('Error registering account: $e');
      error = e is PJSUAError ? e.field0 : e.toString();
      return Future.error(error!);
    }
  }

  /// Calls `sip:phoneNumber@domain` using the microphone and returns its ID.
  ///
  /// Register an account first. Observe [callStateBroadcast] for call progress;
  /// returning an ID does not mean the remote party answered.
  Future<int> call(String phoneNumber, String domain) async {
    if (initialized == false) {
      error = 'SIPService not initialized';
    }
    try {
      final callId = await makeCall(phoneNumber: phoneNumber, domain: domain);
      debugPrint('Call initiated to $phoneNumber with call ID: $callId');

      return callId;
    } catch (e) {
      debugPrint('Error making call to $phoneNumber: $e');
      error = e.toString();
      return Future.error(error.toString());
    }
  }

  /// Dial with a local mono, 16-bit PCM WAV file instead of the microphone.
  /// Keep the file available until the call disconnects. The remote party
  /// hears the recording once after answering; the call then hangs up.
  Future<int> callWav(String phoneNumber, String domain, String path) =>
      sipApi.makeWavCall(phoneNumber: phoneNumber, domain: domain, path: path);

  /// Hangs up [callId] and removes it from [callIds] on success.
  ///
  /// Errors are saved in [error] and forwarded to the caller.
  Future<void> hangup(int callId) async {
    if (initialized == false) {
      error = 'SIPService not initialized';
    }
    try {
      await hangupCall(callId: callId);
      callIds.remove(callId);
      debugPrint('Call with ID $callId hung up successfully');
    } catch (e) {
      debugPrint('Error hanging up call with ID $callId: $e');
      error = e.toString();
      return Future.error(error.toString());
    }
  }
}

import 'dart:async';

import 'package:flutter_rust_sip/flutter_rust_sip.dart' as frs;

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_sip/flutter_rust_sip.dart';
import 'package:flutter_rust_sip/rust/core/types.dart' show PJSUAError;
import 'package:rxdart/subjects.dart' as rx;

class SIPService {
  final Map<int, CallInfo> callIds = {};
  late rx.BehaviorSubject<CallInfo> callStateBroadcast;
  late Stream<CallInfo> callStream;
  late Stream<AccountInfo> accountStream;

  static bool? initialized;
  static SIPService? _instance;
  static String? initializeErr;
  late int accountID;
  late String registrarUri;
  bool registered = false;
  String? error;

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

  Future<void> dispose() async {
    initialized = false;
    await callStateBroadcast.close();
    await destroyPjsua();
    debugPrint('SIPService disposed');
  }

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

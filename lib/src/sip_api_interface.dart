import '../rust/core/dart_types.dart';
import '../rust/core/types.dart';

/// Platform interface for SIP registration, calls, and microphone controls.
///
/// Obtain the shared implementation from `sipApi` in `sip_api.dart`. Initialize
/// the SIP stack with [initPjsua] before setting up an account and placing calls.
/// Operation failures complete their futures with an error.
abstract interface class SipApi {
  /// Loads the native bridge without starting SIP; a no-op on web.
  Future<void> initialize();

  /// Releases the native bridge resources; a no-op on web.
  ///
  /// Shut down calls with [destroyPjsua] before disposing the bridge.
  void dispose();

  /// Starts native SIP with [localPort], [incomingCallStrategy], and [stunSrv].
  ///
  /// Returns zero on success. On web, loads JsSIP instead and ignores these
  /// native settings; incoming browser calls are refused.
  Future<int> initPjsua({
    required int localPort,
    required OnIncommingCall incomingCallStrategy,
    required String stunSrv,
  });

  /// Starts registration with [uri] using [username] and [password].
  ///
  /// [uri] is a host with an optional port, without `sip:`. Returns an account
  /// ID; wait for status code 200 on [registerAccountStream] for success.
  Future<int> accountSetup({
    required String uri,
    required String username,
    required String password,
  });

  /// Registers call state updates; register once and share on native platforms.
  Stream<CallInfo> registerCallStream();

  /// Registers account status updates, including registration success or failure.
  ///
  /// Native platforms have one sink, so register once and share the stream.
  Stream<AccountInfo> registerAccountStream();

  /// Refreshes the native outgoing [callId]'s local watchdog; a no-op on web.
  ///
  /// Refresh roughly every second to avoid the five-second timeout.
  Future<void> markCallAlive({required int callId});

  /// Dials `sip:phoneNumber@domain` with the microphone and returns a call ID.
  ///
  /// Set up an account first, watch [registerCallStream] for progress, and
  /// refresh native calls with [markCallAlive] until they disconnect.
  Future<int> makeCall({required String phoneNumber, required String domain});

  /// Dials with the local mono, 16-bit PCM WAV file at [path] as outbound audio.
  ///
  /// Native only; web throws [UnsupportedError]. Set up an account first. The
  /// file opens before dialing, plays once after call media is confirmed, and
  /// the call hangs up at end of file. Keep the file available until disconnect.
  /// Returns a call ID for [registerCallStream], [markCallAlive], and
  /// [hangupCall]. Microphone access is not required.
  Future<int> makeWavCall({
    required String phoneNumber,
    required String domain,
    required String path,
  });

  /// Hangs up [callId]; invalid or already removed IDs can report an error.
  Future<void> hangupCall({required int callId});

  /// Sets capture [gain] for all calls: 0 mutes, 1 is unity, and 4 is maximum.
  ///
  /// Rejects non-finite or out-of-range values. Requires running native SIP.
  /// Does not adjust remote playback or prerecorded WAV audio.
  Future<void> setMicrophoneGain({required double gain});

  /// Returns the last applied capture gain; native initialization resets it to 1.
  ///
  /// Requires running native SIP and does not track external native changes.
  Future<double> getMicrophoneGain();

  /// Returns capture input level from 0 to 1; poll while call media is active.
  ///
  /// Requires running native SIP. Web measures before gain and returns zero
  /// without active microphone use. This does not measure remote playback.
  Future<double> getMicrophoneLevel();

  /// Shuts down SIP, returning zero on success; stops the JsSIP agent on web.
  ///
  /// Stop heartbeat and microphone polling before calling this method.
  Future<int> destroyPjsua();
}

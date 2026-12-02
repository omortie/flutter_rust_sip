/// The parts of browser SIP that need no browser: addresses and call states.
library;

import '../../rust/core/dart_types.dart';

/// Where JsSIP connects: `/sip` on the address that served the page, over
/// `wss` when the page is secure.
String webSocketUrlFor(Uri page) {
  final scheme = page.scheme == 'https' ? 'wss' : 'ws';
  final port = page.hasPort ? ':${page.port}' : '';
  return '$scheme://${page.host}$port/sip';
}

/// The call state for a JsSIP session event, as the native library reports it.
///
/// Failures are reported as [CallState.disconnected], as PJSIP does; the cause
/// is available in the log.
CallState? callStateFor(String event) => switch (event) {
  'progress' => const CallState.early(),
  'accepted' => const CallState.connecting(),
  'confirmed' => const CallState.confirmed(),
  'ended' || 'failed' => const CallState.disconnected(),
  _ => null,
};

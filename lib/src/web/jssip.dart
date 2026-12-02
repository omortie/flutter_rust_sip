/// The part of JsSIP used by browser SIP, and its loader.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Where the application serves `jssip.min.js`, relative to the page's base
/// address.
const _script = 'jssip/jssip.min.js';

@JS('JsSIP')
external JSObject? get _library;

@JS('JsSIP.UA')
extension type JsSipUa._(JSObject _) implements JSObject {
  external factory JsSipUa(JSObject configuration);

  external void start();
  external void stop();
  external void on(String event, JSFunction handler);
  external JsSipSession call(String target, JSObject options);
}

@JS('JsSIP.WebSocketInterface')
extension type JsSipSocket._(JSObject _) implements JSObject {
  external factory JsSipSocket(String url);
}

extension type JsSipSession._(JSObject _) implements JSObject {
  external void on(String event, JSFunction handler);
  external void terminate([JSObject? options]);
}

extension type JsSipRegistrationEvent._(JSObject _) implements JSObject {
  external JsSipResponse? get response;
  external String? get cause;
}

extension type JsSipResponse._(JSObject _) implements JSObject {
  @JS('status_code')
  external int? get statusCode;
}

extension type JsSipEndEvent._(JSObject _) implements JSObject {
  external String? get cause;
  external String? get originator;
}

extension type JsSipPeerConnectionEvent._(JSObject _) implements JSObject {
  external web.RTCPeerConnection get peerconnection;
}

extension type JsSipNewSessionEvent._(JSObject _) implements JSObject {
  external String get originator;
  external JsSipSession get session;
}

Future<void>? _loading;

/// Loads JsSIP once, unless the page already includes it. A failed attempt is
/// retried by the next call.
Future<void> loadJsSip() async {
  if (_library != null) return;
  try {
    await (_loading ??= _load());
  } catch (_) {
    _loading = null;
    rethrow;
  }
}

Future<void> _load() {
  final loaded = Completer<void>();
  final script = web.HTMLScriptElement()..src = _script;
  script.onload = ((web.Event _) => loaded.complete()).toJS;
  script.onerror = ((web.Event _) {
    script.remove();
    loaded.completeError(StateError('Could not load JsSIP from $_script'));
  }).toJS;
  web.document.head!.appendChild(script);
  return loaded.future;
}

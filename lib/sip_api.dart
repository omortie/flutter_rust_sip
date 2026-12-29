import 'src/sip_api_interface.dart';
import 'src/sip_api_native.dart'
    if (dart.library.js_interop) 'src/sip_api_web.dart'
    as platform;

export 'src/sip_api_interface.dart';

/// The shared SIP implementation selected for the current platform.
///
/// Uses PJSIP through Rust on native platforms and JsSIP in browsers. Prefer
/// the functions in `flutter_rust_sip.dart` for the common operations.
final SipApi sipApi = platform.createSipApi();

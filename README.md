# flutter_rust_sip

A cross-platform SIP (Session Initiation Protocol) client built for Flutter using C/Rust FFI.

## Web

PJSIP cannot be compiled for web, so browsers use
[JsSIP](https://jssip.net) (MIT) with the same Dart API: registration, calls,
call states, and the microphone gain and level. The browser sends the
microphone with WebRTC.

The application must provide:

- **The JsSIP file**, served as `jssip/jssip.min.js` next to the page's
  `index.html` (with JsSIP's licence), so no CDN is required. Build it from
  JsSIP 3.13.9 with [esbuild](https://esbuild.github.io):

  ```sh
  npm install --save-exact jssip@3.13.9 esbuild
  npx esbuild node_modules/jssip/lib/JsSIP.js --bundle --format=iife     --global-name=JsSIP --platform=browser --minify --outfile=jssip.min.js
  ```

- **A SIP server that accepts SIP over WebSocket** at `/sip` on the address that
  serves the page (`wss` when the page is secure), and that converts WebRTC audio
  for the devices it calls. Sign in uses the same SIP account as on other
  platforms.
- A page on `https` or `localhost`, which browsers require for the microphone.

Differences on web:

- The browser asks for microphone permission when the first call starts.
- Calls to the application are refused; only outgoing calls are supported.
- `stunSrv` is ignored: calls go to the server's media relay, and waiting for a
  distant STUN server could delay a call by tens of seconds.
- A failed call is reported as `CallState.disconnected`, as on other platforms.
- `getMicrophoneLevel` reads the microphone before gain, and is 0 when no call
  uses it.

## Features

- SIP registration and call handling
- High performance via Rust FFI
- SIP Credentials to work with SIP servers

## Getting Started

Requires Flutter 3.50.3 or newer (Dart 3.14.3 or newer).

### Dependencies

Install Flutter, the Rust toolchain pinned in `rust/rust-toolchain.toml`, and
the native tools required by your platform. Native binding generation requires
Clang/libclang.

#### Bundled PJSIP bindings and prebuilt libraries

The Rust FFI bindings for [PJSIP](https://pjsip.org/) are maintained here in
[`crates/pjsip-sys`](crates/pjsip-sys), with pinned upstream headers. Bindings
are generated with [bindgen](https://rust-lang.github.io/rust-bindgen/) and
exposed to the Rust SIP core as the `pjsip` library.

**There is no dependency on the separate `omortie/pjsip-sys` repository.**
You do not need to clone it, initialize submodules, or compile PJSIP. During a
native build, the local crate:

1. Selects a prebuilt PJSIP ZIP for the target platform and architecture.
2. Downloads it and `SHA256SUMS` from this repository's
   [`pre-compiled` release](https://github.com/omortie/flutter_rust_sip/releases/tag/pre-compiled).
3. Verifies its SHA-256 checksum, extracts the static libraries, and caches the
   archive under Cargo's build output directory for subsequent builds.
4. Generates Rust bindings from the bundled headers and links the libraries.

Your application and Rust code still compile normally. PJSIP itself is supplied
as prebuilt libraries. The release assets used by this setup are:

| Platform | Architecture | Prebuilt ZIP |
| --- | --- | --- |
| Linux (GNU) | x86_64 | `x86_64-pc-linux-gnu.zip` |
| Android | ARM64 | `aarch64-unknown-linux-android.zip` |
| Android | x86_64 | `x86_64-pc-linux-android.zip` |
| Windows (MSVC) | x86_64 | `x86_64-x64-vc14-Release.zip` |

Linux x86_64 and an Android x86_64 emulator have been validated. Windows and
Android ARM64 have not been tested as part of this consolidation. macOS and iOS
prebuilts are not configured. Web uses JsSIP as described above.

For offline builds, place the target ZIP and `SHA256SUMS` in a local directory:

```sh
PJSIP_SYS_PREBUILT_DIR=/absolute/path/to/release-assets \
  cargo +1.93.1 check --locked
```

For Flutter, put that setting in `$HOME/cross_build.env`, because the native
asset hook filters custom process environment variables. Rust dependencies
must also be cached for a completely offline build. See the
[PJSIP maintenance guide](crates/pjsip-sys/README.md) for release uploads, cache
management, header/configuration provenance, and native smoke tests.

#### Ubuntu

Linux builds need OpenSSL, zlib, ALSA, UUID, and GTK development libraries in
addition to the build tools:

```sh
sudo apt install cmake build-essential ninja-build clang libclang-dev pkg-config \
  libgtk-3-dev libssl-dev zlib1g-dev libasound2-dev uuid-dev
```

### Build the example

1. Clone the repository:

    ```sh
    git clone https://github.com/omortie/flutter_rust_sip.git
    cd flutter_rust_sip
    ```

2. Go to the `example` and Run the app:

    ```sh
    cd example
    flutter run
    ```

#### Android

Android builds require a Linux host with the Android SDK and NDK installed.
The native build hook uses the NDK selected by Flutter for cross-compilation
and for bundling `libc++_shared.so`; no home-directory environment file is
required. Target your Android device and build the example with `flutter run`.

The Android plugin supplies the Java VM to PJSIP before SIP initialization.
Standard Flutter apps register it automatically; custom Flutter engines must
register `FlutterRustSipPlugin` before initializing SIP. PJSIP needs this even
for registration because its Android UUID generator uses Java. The current
bundled Android PJSIP library supports four concurrent accounts. Further
registration attempts return a readable account-creation error rather than
aborting the app. Each registration attempt that creates an account consumes a
slot even if the server later rejects the registration.

To run the native bridge integration tests on the emulator, from `example/`:

```sh
flutter test --no-pub integration_test/native_bridge_test.dart -d emulator-5554
```

These tests verify library loading, bridge compatibility, and native error
handling. They do not register a SIP account or place a call.

## Regenerating the Rust/Dart bridge

The Rust runtime, Dart runtime, and generator must all use FRB revision
`d1c1957a045825434c86ef6bc936c3299431c5fb` (`2.14.0-beta.2`) from
[FRB PR #3527](https://github.com/fzyzcjy/flutter_rust_bridge/pull/3527).
The Git dependency is intentional until this native-symbol-prefix support is
released; this checkout is not currently publishable to pub.dev.

With Flutter/Dart on `PATH`, run from the repository root:

```sh
cargo install flutter_rust_bridge_codegen --locked \
  --git https://github.com/shri-acha/flutter_rust_bridge \
  --rev d1c1957a045825434c86ef6bc936c3299431c5fb \
  --root target/frb-codegen
flutter pub get
target/frb-codegen/bin/flutter_rust_bridge_codegen generate \
  --skip-fvm-install --no-auto-upgrade-dependency
```

The generator's dependency-version heuristic can warn about these Git pins;
verify the resolved revision in `Cargo.lock` and both `pubspec.lock` files rather
than replacing them with registry versions. Dependency checks remain enabled.
Commit the regenerated Rust and Dart files together. Keep the runtime's default
codegen-version and content-hash checks enabled; do not bypass mismatches.
`native_symbol_prefix: flutter_rust_sip_` isolates this library's FRB dispatch and
content-hash exports from other FRB libraries loaded into the same process. The native asset hook and
library loader configuration are unchanged; the prefix is not a library filename.

Validate with the toolchain pinned in `rust/rust-toolchain.toml`:

```sh
cargo +1.93.1 check --locked
cargo +1.93.1 test --locked
flutter analyze
flutter test test/native_bridge_test.dart
```

The native smoke test exercises the asset hook, strict bridge initialization,
and error serialization without opening a SIP account or an audio device.
It requires the platform's PJSIP build dependencies listed above. It does not
verify live calls or microphone delivery.

If the host FRB filename loader cannot find the hook-built library, set
`FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` to the directory containing the
native asset's shared library (reported by the build hook). Version and
content-hash checks should remain enabled.

Run the native registration test separately because PJSUA has process-global
state and the regular unit tests require it to be stopped:

```sh
cargo +1.93.1 test --locked --lib registers_accounts_and_reports_invalid_uri -- --ignored --test-threads=1
```

This uses a loopback UDP registrar to exercise a Digest challenge, anonymous
registration, repeated account creation/deletion, and invalid input. It uses
the null sound device and requires no SIP credentials or external server.
A host test does not confirm Android ABI compatibility; the Android example
must also be tested on a device with its packaged native libraries.

With an Android emulator running, test the packaged libraries and registration
callbacks through the Flutter bridge:

```sh
cd example
flutter test integration_test/account_registration_test.dart -d emulator-5554
```

The test starts its registrar inside the Android app and covers authenticated
and anonymous registration, repeated account creation, and invalid input.

## Project Structure

- `lib/` - Flutter/Dart code
- `rust/` - Rust SIP core
- `crates/pjsip-sys/` - PJSIP bindings, pinned headers, and prebuilt library downloader
- `example/` - A simple example of using SIP lib in Flutter

### Acknowledgement

- [sip-phone-rs](https://github.com/Charles-Schleich/sip-phone-rs) provided helper inspiration.
- The local PJSIP bindings were originally imported from
  [pjsip-sys](https://github.com/omortie/pjsip-sys); that repository is credited
  for its original work and is no longer a build dependency.
- The vendored PJSIP headers retain their upstream copyright notices and
  [licence](crates/pjsip-sys/pjproject/COPYING).

## Microphone controls (native platforms)

After `init()` succeeds, `getMicrophoneGain()` reads the last successfully applied capture gain and
`setMicrophoneGain(gain: 1.5)` adjusts it for **all** calls. The supported range
is 0 (mute) through 4; 1 is unchanged input. Invalid/non-finite values and calls
outside the running PJSUA lifecycle return errors. Gain is session-local.

Poll `getMicrophoneLevel()` during active call media, for example every 100 ms,
for a 0..1 input meter. Stop polling on disconnect/disposal and surface errors
as unavailable input. This measures the sound-device capture port, not remote
speaker audio, and does not prove delivery at the remote device. The meter is
an input measurement; applications should show muted state when gain is zero.
Web throws `UnsupportedError` for these APIs because it has no PJSIP audio.

The gain getter uses a primitive-only record of successful setter calls rather
than `pjsua_conf_get_port_info`: bundled `pjsip-sys` binaries can have a different
`PJSUA_MAX_CONF_PORTS` than generated bindings, making that variable-size struct
unsafe to pass across FFI. The value resets to unity on successful initialization;
external native code changing gain directly is not reflected in this getter.

## Prerecorded calls (native platforms)

After setting up a SIP account, `SIPService.callWav(number, domain, path)` dials
with a local mono, 16-bit PCM WAV file as the only outbound audio source. The
player opens before dialing, waits for confirmed call media, plays once, and
hangs up at the end of the file. A WAV call can run without microphone access.
If the answered call cannot send audio for five seconds, it reports an error
and hangs up. The returned ID works with the normal call state stream and
`hangup` method. Keep the local file available until that call disconnects.
A file that PJSIP cannot open fails before any SIP call is placed.

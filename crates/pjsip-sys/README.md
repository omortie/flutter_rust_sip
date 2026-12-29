# PJSIP bindings and prebuilt libraries

This workspace crate is imported from `omortie/pjsip-sys` commit
`c6762130fc32b5e5277dd66f2c6ca3c4d441af5b`. Its Rust library is still named
`pjsip`, so importing it does not change the SIP core's API.

Normal builds **do not compile PJSIP**. They generate Rust bindings from the
vendored headers and link downloaded static libraries. No Git checkout or
submodule initialization is needed.

## Release assets

The build script downloads from:

```text
https://github.com/omortie/flutter_rust_sip/releases/download/pre-compiled/
```

Create that release and upload the existing prebuilt ZIPs, unchanged, together
with `SHA256SUMS`. The artifact names used by the build script are:

| Cargo target | Release asset |
| --- | --- |
| `x86_64-unknown-linux-gnu` | `x86_64-pc-linux-gnu.zip` |
| `aarch64-unknown-linux-gnu` | `aarch64-unknown-linux-gnu.zip` |
| `aarch64-linux-android` | `aarch64-unknown-linux-android.zip` |
| `x86_64-linux-android` | `x86_64-pc-linux-android.zip` |
| `x86_64-pc-windows-msvc` | `x86_64-x64-vc14-Release.zip` |

Only advertise targets for which you have uploaded and tested an artifact.
Other targets fail explicitly; there is no fallback to compiling PJSIP or to
the old repository's releases. The table preserves the old artifact naming
convention; it is not a claim that every target has been tested.

In a directory containing **only the ZIPs for this release**, generate the
checksum manifest on Linux:

```sh
sha256sum *.zip > SHA256SUMS
sha256sum --check SHA256SUMS
```

Upload `SHA256SUMS` and all the ZIPs to the release before switching consumers
to this version. All platforms share the same manifest. A build verifies its
ZIP against this manifest before extracting it. This uses the same
`pre-compiled` release tag and ZIP filenames as the original `pjsip-sys` repo.
If you update that release, regenerate and upload `SHA256SUMS` with the ZIPs;
existing consumers must clear their Cargo build cache to fetch the updated files.

The downloaded ZIP and manifest are cached under Cargo's `OUT_DIR`, separately
for each build configuration and release. Subsequent build-script runs reuse
them; `cargo clean` clears this cache. Extracted libraries and generated headers
also live in `OUT_DIR`, keeping the crate's source tree read-only.

## Local archives / offline builds

Set an absolute directory containing the target ZIP and `SHA256SUMS` to bypass
downloads entirely:

```sh
PJSIP_SYS_PREBUILT_DIR=/absolute/path/to/release-assets \
  cargo +1.93.1 check --locked
```

This uses the same checksum verification, extraction, and linking as release
downloads. Cargo's other Rust dependencies must also be cached for a completely
offline build (`--offline`). This is also the way to validate the migration
before publishing the release assets.

For Flutter, put `PJSIP_SYS_PREBUILT_DIR=/absolute/path/to/release-assets` in
`$HOME/cross_build.env`; the native asset hook forwards it to Cargo. Flutter
filters custom process environment variables, so setting it only on the
`flutter` command is insufficient.

For the native bridge smoke test on Linux, the pinned FRB loader may need an
explicit path to the hook-produced library. From the repository root, run:

```sh
FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR="$PWD/build/native_assets/linux" \
  flutter test --no-pub test/native_bridge_test.dart
```

This retains FRB's bridge version and content-hash checks.

For Android, the example exposes the same checks as an integration test. Start
an emulator, run `flutter pub get` in `example/`, then run:

```sh
cd example
flutter test --no-pub integration_test/native_bridge_test.dart -d emulator-5554
```

Use the device ID reported by `flutter devices`. The project requires Flutter
3.50.3 / Dart 3.14.3 or newer, with updated Android Gradle tooling. Android 17
x86_64 registration was validated with that SDK and NDK 30.0.16248370. The hook
uses Flutter's selected compiler to locate the NDK and passes it to Cargo so
bindgen and bundled libc++ use the same toolchain. `ANDROID_NDK_HOME` (then
`cross_build.env`) is the fallback when no Android compiler is supplied.
The integration test checks native library loading, bridge compatibility, and
native error handling; it does not register an account or place a call.

## Headers and configuration

`pjproject/` contains only the five upstream include trees, `version.mak`, and
the upstream licence, copied from PJSIP commit
`97deb021db12eb657e75f847fb42a92a9330ef16` (the submodule revision used by the
imported binding). It contains no native binaries or native build step.
Preserve the upstream copyright notices and [COPYING](pjproject/COPYING).
The original binding is credited above; its imported commit has no standalone
licence file.

`config_site.h` is the configuration used by the original binding. It is staged
as `pj/config_site.h` in `OUT_DIR` for bindgen. Keep the PJSIP revision, headers,
configuration, and prebuilt archives together when updating them. In particular,
this consolidation does not fix existing header/binary configuration differences
documented in the main README.

Android binding generation retains `ANDROID_NDK_HOME` and `ANDROID_API_LEVEL`
(default `35`). Native system library requirements remain unchanged. Generating
Rust bindings requires libclang; it does not compile PJSIP.

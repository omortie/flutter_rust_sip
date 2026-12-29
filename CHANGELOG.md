# Changelog

## [1.1.7]

* Add the ability to play a wave file through a call
* Include `pjsip-sys` and its pinned headers in the workspace. Keep using
  prebuilt PJSIP libraries, downloaded from this repository's releases with
  checksum verification and a local archive option for offline builds.
* Support the web target with JsSIP: registration, outgoing calls, call states
  and the microphone gain and level. Applications serve `jssip/jssip.min.js`.

## [1.1.6]

* Updated `pjsip-sys` dependency with support for up to 20 simultaneous calls
* Added rlutter support for example app

## [1.1.5]

* Bumped flutter_rust_bridge version to 2.13.0

## [1.1.4]

* Bundle libc++_shared on Android builds

## [1.1.3]

* Bump flutter_rust_bridge version

## [1.1.2]

* Bump dependencies versions
* Added no-op support for web builds

## [1.1.0]

* Increase big version to avoid pjsip errors

## [1.0.2]

* Fixed missing freezed generated files

## [1.0.1]

* Added pub info
* Removed not-necessary example from Rust

## [1.0.0]

* Initial release with minimum functionality
* Minimal Android support
* Registeration and call update streams

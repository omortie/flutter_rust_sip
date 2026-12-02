# flutter_rust_sip_example

Demonstrates `flutter_rust_sip`: register a SIP account and place calls.

## Web

The example builds for web and serves JsSIP from `web/jssip/`:

```sh
flutter build web --base-href /
```

In a browser the library connects to `/sip` on the address that serves the page, so
serve the build behind a web server that proxies `/sip` to your SIP server's
WebSocket listener (for example Caddy `reverse_proxy` with `wss` in front), and that
converts WebRTC audio (for example with RTPEngine). `flutter run -d chrome` has no
such route, so it cannot register. The server port in the form is ignored on web, the
page must use `https` or `localhost` for the microphone, and the browser asks for
microphone permission when a call starts.

See the package README for how `web/jssip/jssip.min.js` is built.

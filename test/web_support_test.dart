import 'package:flutter_rust_sip/rust/core/dart_types.dart';
import 'package:flutter_rust_sip/src/web/sip_web_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('webSocketUrlFor', () {
    test('uses wss for a secure page and keeps its port', () {
      expect(
        webSocketUrlFor(Uri.parse('https://t5hob.example/app/')),
        'wss://t5hob.example/sip',
      );
      expect(
        webSocketUrlFor(Uri.parse('https://t5hob.example:8443/app/')),
        'wss://t5hob.example:8443/sip',
      );
    });

    test('uses ws for a plain page', () {
      expect(
        webSocketUrlFor(Uri.parse('http://127.0.0.1:8792/app/#/dashboard')),
        'ws://127.0.0.1:8792/sip',
      );
      expect(
        webSocketUrlFor(Uri.parse('http://localhost/')),
        'ws://localhost/sip',
      );
    });
  });

  group('callStateFor', () {
    test('follows a call from ringing to confirmed', () {
      expect(callStateFor('progress'), const CallState.early());
      expect(callStateFor('accepted'), const CallState.connecting());
      expect(callStateFor('confirmed'), const CallState.confirmed());
    });

    test('reports both endings and failures as disconnected', () {
      expect(callStateFor('ended'), const CallState.disconnected());
      expect(callStateFor('failed'), const CallState.disconnected());
    });

    test('ignores events that are not call states', () {
      expect(callStateFor('peerconnection'), isNull);
      expect(callStateFor('muted'), isNull);
    });
  });
}

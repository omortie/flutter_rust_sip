import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_sip/rust/api/simple.dart' as sip;
import 'package:flutter_rust_sip/rust/core/dart_types.dart';
import 'package:flutter_rust_sip/rust/core/types.dart';
import 'package:flutter_rust_sip/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// Run with: cd example && flutter test integration_test/account_registration_test.dart -d emulator-5554
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('registers accounts through the Android native bridge', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final registrar = await _Registrar.start();
      final updates = <AccountInfo>[];
      StreamSubscription<AccountInfo>? subscription;
      var running = false;
      await RustLib.init();
      try {
        await expectLater(
          sip.accountSetup(
            uri: registrar.uri,
            username: 'alice',
            password: 'test-password',
          ),
          throwsA(isA<PJSUAError>()),
        );
        subscription = sip.registerAccountStream().listen(updates.add);
        await sip.initPjsua(
          localPort: 0,
          incomingCallStrategy: OnIncommingCall.ignore,
          stunSrv: '',
          logLevel: LogLevel.info,
        );
        running = true;

        await expectLater(
          sip.accountSetup(
            uri: 'invalid host',
            username: 'alice',
            password: 'test-password',
          ),
          throwsA(isA<PJSUAError>()),
        );
        await expectLater(
          sip.accountSetup(
            uri: registrar.uri,
            username: 'alice',
            password: 'secret\u0000password',
          ),
          throwsA(isA<PJSUAError>()),
        );

        // Responses arrive after accountSetup returns and its temporary Rust
        // config/string allocations have been released.
        for (var index = 0; index < 4; index++) {
          final authenticated = index < 3;
          final account = await sip.accountSetup(
            uri: registrar.uri,
            username: authenticated ? 'alice' : '',
            password: authenticated ? 'test-password-$index' : '',
          );
          expect(account, greaterThanOrEqualTo(0));
          final deadline = DateTime.now().add(const Duration(seconds: 10));
          while (!updates.any(
            (update) => update.accId == account && update.statusCode == 200,
          )) {
            if (DateTime.now().isAfter(deadline)) {
              fail('No registration callback for account $account: $updates');
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          debugPrint(
            'REGISTER account=$account authenticated=$authenticated: 200',
          );
        }
        expect(registrar.challenges, greaterThanOrEqualTo(3));
        expect(registrar.authorizedRequests, greaterThanOrEqualTo(3));
        const capacityMessage =
            'Cannot register another SIP account: all 4 account slots are in use. '
            'Restart the app before registering another account.';
        for (var attempt = 0; attempt < 3; attempt++) {
          await expectLater(
            sip.accountSetup(
              uri: registrar.uri,
              username: 'alice',
              password: 'test-password',
            ),
            throwsA(const PJSUAError.accountCreationError(capacityMessage)),
          );
        }
        // A subsequent native call must still work after repeated rejections.
        expect(await sip.getMicrophoneGain(), 1.0);
        debugPrint(
          'Account limit returned a readable error; app remains alive',
        );
        debugPrint(
          'Registration checks passed: ${registrar.challenges} challenges, '
          '${registrar.authorizedRequests} authenticated requests, '
          '${updates.length} native callbacks',
        );
      } finally {
        if (running) await sip.destroyPjsua();
        await subscription?.cancel();
        await registrar.close();
        RustLib.dispose();
      }
    });
  });
}

class _Registrar {
  _Registrar(this.socket);

  final RawDatagramSocket socket;
  late final StreamSubscription<RawSocketEvent> subscription;
  var challenges = 0;
  var authorizedRequests = 0;

  String get uri => '127.0.0.1:${socket.port}';

  static Future<_Registrar> start() async {
    final server = _Registrar(
      await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    server.subscription = server.socket.listen(server.receive);
    return server;
  }

  void receive(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    Datagram? packet;
    while ((packet = socket.receive()) != null) {
      final datagram = packet!;
      final request = utf8.decode(datagram.data);
      expect(request, startsWith('REGISTER '));
      final headers = <String, String>{};
      for (final line in request.split('\r\n').skip(1)) {
        final colon = line.indexOf(':');
        if (colon > 0) {
          headers[line.substring(0, colon).toLowerCase()] = line
              .substring(colon + 1)
              .trim();
        }
      }
      final authenticated =
          headers['authorization']?.startsWith('Digest ') ?? false;
      final anonymous = !headers['to']!.contains('alice@');
      final success = authenticated || anonymous;
      if (authenticated) authorizedRequests++;
      if (!success) challenges++;
      final response = StringBuffer(
        'SIP/2.0 ${success ? '200 OK' : '401 Unauthorized'}\r\n',
      );
      for (final name in ['via', 'from', 'to', 'call-id', 'cseq']) {
        response.write('$name: ${headers[name]}');
        if (name == 'to' && !headers[name]!.contains(';tag=')) {
          response.write(';tag=local-registrar');
        }
        response.write('\r\n');
      }
      if (success) {
        response.write('Contact: ${headers['contact']}\r\nExpires: 300\r\n');
      } else {
        response.write(
          'WWW-Authenticate: Digest realm="local-test", '
          'nonce="registration-test", algorithm=MD5, qop="auth"\r\n',
        );
      }
      response.write('Content-Length: 0\r\n\r\n');
      socket.send(
        utf8.encode(response.toString()),
        datagram.address,
        datagram.port,
      );
    }
  }

  Future<void> close() async {
    await subscription.cancel();
    socket.close();
  }
}

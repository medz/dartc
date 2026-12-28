/// The client against the server of OpenSSL, over sockets.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tls/io.dart';

import 'support/openssl.dart';

/// Starts a server that says every line backwards, and gives its port.
Future<int> _serve(String key, List<String> options) async {
  final server = await Process.start('openssl', [
    ...['s_server', '-accept', '127.0.0.1:0', '-rev', '-alpn', 'h2,echo'],
    ...['-cert', fileOf(key, 'pem'), '-key', fileOf(key, 'key'), ...options],
  ]);
  addTearDown(server.kill);
  final errors = server.stderr.transform(utf8.decoder).join();
  final port = Completer<int>();
  server.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(
        (line) {
          if (line.startsWith('ACCEPT') && !port.isCompleted) {
            port.complete(int.parse(line.split(':').last));
          }
        },
        onDone: () async {
          if (!port.isCompleted) port.completeError(StateError(await errors));
        },
      );
  return port.future;
}

Future<void> _talk(String key, List<String> options, {String? own}) async {
  final port = await _serve(key, options);
  final client = await TlsSocket.secure(
    await Socket.connect('127.0.0.1', port),
    host: hostName,
    roots: TlsRoots.pem(await File(fileOf(key, 'pem')).readAsString()),
    protocols: ['echo'],
    identity: own == null
        ? null
        : TlsIdentity.pem(
            await File(fileOf(own, 'pem')).readAsString(),
            await File(fileOf(own, 'key')).readAsString(),
          ),
  );
  addTearDown(client.destroy);
  expect(client.selectedProtocol, 'echo');
  // More than one record.
  final line = '${'0123456789' * 1000}abc';
  client.writeln(line);
  // The server of OpenSSL 1.1 ends without saying so, so its end is not read.
  final lines = client.cast<List<int>>().transform(utf8.decoder);
  expect(
    await lines.transform(const LineSplitter()).first,
    line.split('').reversed.join(),
  );
}

/// What a client that is built to be compact gets from a server.
Future<String> _sayCompactly(
  List<String> options, {
  required String trusts,
}) async {
  // Others run the tests of this package from above it.
  const script = 'test/support/compact_client.dart';
  // The program that runs is this one where dartc has built the tests.
  final command = Platform.environment['DARTC'] ?? 'dart';
  final result = await Process.run(command, [
    'run',
    '-Dtls.compact=true',
    File(script).existsSync() ? script : 'pub/tls/$script',
    '${await _serve('p256', options)}',
    fileOf(trusts, 'pem'),
  ]);
  return '${result.stdout}${result.stderr}'.trim();
}

void main() {
  useKeys();
  _compactPrograms();

  group('TLS 1.3 with', () {
    for (final suite in [
      'TLS_AES_128_GCM_SHA256',
      'TLS_AES_256_GCM_SHA384',
      'TLS_CHACHA20_POLY1305_SHA256',
    ]) {
      test(suite, () => _talk('p256', ['-tls1_3', '-ciphersuites', suite]));
    }
    for (final key in keys.keys) {
      for (final group in ['X25519', 'P-256', 'P-384']) {
        test('$key and $group', () {
          return _talk(key, ['-tls1_3', '-groups', group]);
        });
      }
    }
  });

  group('TLS 1.2 with', () {
    for (final suite in [
      'AES128-GCM-SHA256',
      'AES256-GCM-SHA384',
      'CHACHA20-POLY1305',
    ]) {
      for (final (key, kind) in [
        ('p256', 'ECDSA'),
        ('p384', 'ECDSA'),
        ('rsa', 'RSA'),
      ]) {
        test('$key and $suite', () {
          return _talk(key, ['-tls1_2', '-cipher', 'ECDHE-$kind-$suite']);
        });
      }
    }
    for (final group in ['X25519', 'P-256', 'P-384']) {
      test(group, () => _talk('p256', ['-tls1_2', '-groups', group]));
    }
  });

  group('a client that shows who it is with', () {
    for (final version in ['-tls1_3', '-tls1_2']) {
      for (final own in keys.keys) {
        test('$own and $version', () {
          return _talk('p256', [
            ...[version, '-Verify', '1', '-verify_return_error'],
            ...['-CAfile', fileOf(own, 'pem')],
          ], own: own);
        });
      }
      test('no key that the server takes and $version', () {
        return _talk('p256', [
          ...[version, '-verify', '1'],
          ...['-client_sigalgs', 'ecdsa_secp384r1_sha384'],
        ], own: 'rsa');
      });
    }
  });

  test('a key of somebody else is refused', () async {
    final [own, other] = [
      for (final name in ['p256', 'p384'])
        await File(fileOf(name, 'pem')).readAsString(),
    ];
    final key = await File(fileOf('p256', 'key')).readAsString();
    for (final certificates in ['$own$other', '$other$own']) {
      expect(TlsIdentity.pem(certificates, key).certificates, hasLength(1));
    }
    for (final certificates in [other, '']) {
      expect(
        () => TlsIdentity.pem(certificates, key),
        throwsA(isA<TlsFailure>()),
      );
    }
  });

  test('HttpClient can use it', _http);
}

Future<void> _http() async {
  final server = await HttpServer.bindSecure(
    '127.0.0.1',
    0,
    SecurityContext()
      ..useCertificateChain(fileOf('p256', 'pem'))
      ..usePrivateKey(fileOf('p256', 'key')),
  );
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    final length = await request.fold(0, (sum, part) => sum + part.length);
    request.response.write('$length');
    await request.response.close();
  });
  final roots = TlsRoots.pem(await File(fileOf('p256', 'pem')).readAsString());
  var count = 0;
  final client = HttpClient()
    ..connectionFactory = (url, proxyHost, proxyPort) {
      count++;
      return TlsSocket.startConnect(
        url.host,
        url.port,
        roots: roots,
        // The name of the certificate is another one.
        onBadCertificate: (failure, _) => failure.alert == .badCertificate,
      );
    };
  addTearDown(() => client.close(force: true));
  for (final length in [3, 1000000]) {
    final request = await client.postUrl(
      Uri.parse('https://127.0.0.1:${server.port}/'),
    );
    request.add(List.filled(length, 7));
    final response = await request.close();
    expect(await utf8.decodeStream(response), '$length');
  }
  expect(count, 1, reason: 'The connection can be used again.');
}

void _compactPrograms() {
  group('a compact program and', () {
    for (final (options, said) in [
      (['-tls1_3'], 'cba'),
      (['-tls1_3', '-groups', 'P-384'], 'cba'),
      (['-tls1_3', '-ciphersuites', 'TLS_AES_256_GCM_SHA384'], 'cba'),
      (['-tls1_2'], 'cba'),
      (
        ['-tls1_3', '-ciphersuites', 'TLS_CHACHA20_POLY1305_SHA256'],
        contains('handshakeFailure'),
      ),
    ]) {
      test(options.join(' '), () async {
        expect(await _sayCompactly(options, trusts: 'p256'), said);
      });
    }
    test('a certificate that it does not trust', () async {
      final said = await _sayCompactly(const [], trusts: 'rsa');
      expect(said, contains('No trusted root'));
    });
  });
}

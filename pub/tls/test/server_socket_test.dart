/// The server over sockets, against the clients of this package, of OpenSSL and
/// of `dart:io`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tls/io.dart';

import 'support/openssl.dart';
import 'support/records.dart';

Future<String> _read(String key, String kind) =>
    File(fileOf(key, kind)).readAsString();

Future<TlsIdentity> _identity(String key) async =>
    .pem(await _read(key, 'pem'), await _read(key, 'key'));

Future<TlsRoots> _roots(String key) async => .pem(await _read(key, 'pem'));

/// Listens as [key], and sends back what a client says up to the end of a line.
/// With [clients], a client has to have that key.
Future<TlsServerSocket> _serve(
  String key, {
  String? clients,
  bool needsClient = true,
  void Function(Object error, StackTrace trace)? onFailure,
  Duration patience = const Duration(seconds: 30),
}) async {
  final server = await TlsServerSocket.bind(
    '127.0.0.1',
    0,
    identity: await _identity(key),
    protocols: ['h2', 'echo'],
    roots: clients == null ? null : await _roots(clients),
    needsClient: needsClient,
    onFailure: onFailure,
    patience: patience,
  );
  addTearDown(server.close);
  server.listen((socket) async {
    final secured = socket as TlsSocket;
    final text = StringBuffer(
      '${secured.selectedProtocol} ${secured.certificates.length} ',
    );
    await for (final part in secured.map(utf8.decode)) {
      text.write(part);
      if (part.endsWith('\n')) break;
    }
    secured.write(text);
    await secured.close();
    secured.destroy();
  });
  return server;
}

/// Lets OpenSSL talk to a server that is [key], and gives what that answered.
Future<String> _ask(
  TlsServerSocket server,
  String key,
  String text, [
  List<String> options = const [],
]) async {
  final client = await Process.start('openssl', [
    ...['s_client', '-connect', '127.0.0.1:${server.port}', '-quiet'],
    ...['-CAfile', fileOf(key, 'pem'), '-verify_return_error'],
    ...['-verify_hostname', hostName, '-alpn', 'echo', ...options],
  ]);
  client.stdin.write(text);
  final errors = client.stderr.transform(utf8.decoder).join();
  final answer = await client.stdout.transform(utf8.decoder).join();
  await client.exitCode;
  if (answer.isEmpty) printOnFailure(await errors);
  return answer;
}

/// More than one record.
final _line = '${'0123456789' * 2000}\n';

void main() {
  setUpAll(makeKeys);
  tearDownAll(() => files.delete(recursive: true));
  group('OpenSSL speaks TLS 1.3 with', _new);
  group('OpenSSL speaks TLS 1.2 with', _old);
  group('OpenSSL shows who it is with', _clients);
  test('a client that says nothing does not stop the others', _silence);
  test('a client that is not trusted is no connection', _distrust);
  test('HttpServer can use it', _http);
}

void _talks(String name, String key, List<String> options) => test(
  name,
  () async => expect(
    await _ask(await _serve(key), key, _line, options),
    'echo 0 $_line',
  ),
);

void _new() {
  for (final suite in [
    'TLS_AES_128_GCM_SHA256',
    'TLS_AES_256_GCM_SHA384',
    'TLS_CHACHA20_POLY1305_SHA256',
  ]) {
    _talks(suite, 'p256', ['-tls1_3', '-ciphersuites', suite]);
  }
  for (final key in keys.keys) {
    _talks(key, key, ['-tls1_3']);
  }
  for (final group in ['X25519', 'P-256', 'P-384']) {
    _talks(group, 'p256', ['-tls1_3', '-groups', group]);
    // The client brings no key for it at first.
    _talks('$group when asked', 'p256', ['-tls1_3', '-groups', 'X448:$group']);
  }
}

void _old() {
  for (final suite in [
    'AES128-GCM-SHA256',
    'AES256-GCM-SHA384',
    'CHACHA20-POLY1305',
  ]) {
    for (final key in keys.keys) {
      final kind = key == 'rsa' ? 'RSA' : 'ECDSA';
      _talks('$key and $suite', key, [
        ...['-tls1_2', '-cipher', 'ECDHE-$kind-$suite'],
      ]);
    }
  }
  for (final group in ['X25519', 'P-256', 'P-384']) {
    _talks(group, 'rsa', ['-tls1_2', '-groups', group]);
  }
}

void _clients() {
  for (final version in ['-tls1_3', '-tls1_2']) {
    for (final own in keys.keys) {
      test('$own and $version', () async {
        final server = await _serve('p256', clients: own);
        final options = [
          ...[version, '-cert', fileOf(own, 'pem')],
          ...['-key', fileOf(own, 'key')],
        ];
        expect(await _ask(server, 'p256', _line, options), 'echo 1 $_line');
      });
    }
    test('nothing and $version', () async {
      final failures = <Object>[];
      final free = await _serve('p256', clients: 'rsa', needsClient: false);
      expect(await _ask(free, 'p256', _line, [version]), 'echo 0 $_line');
      final strict = await _serve(
        'p256',
        clients: 'rsa',
        onFailure: (error, _) => failures.add(error),
      );
      expect(await _ask(strict, 'p256', _line, [version]), isEmpty);
      expect(failures.single, isA<TlsFailure>());
    });
  }
}

Future<void> _silence() async {
  final failed = Completer<Object>();
  final server = await _serve(
    'p256',
    patience: const Duration(seconds: 1),
    onFailure: (error, _) => failed.complete(error),
  );
  final silent = await Socket.connect('127.0.0.1', server.port);
  addTearDown(silent.destroy);
  expect(await _ask(server, 'p256', 'a\n'), 'echo 0 a\n');
  expect(await failed.future, isA<Exception>());
  await silent.drain<void>();
}

Future<void> _distrust() async {
  final failed = Completer<Object>();
  final server = await _serve(
    'p256',
    clients: 'rsa',
    onFailure: (error, _) => failed.complete(error),
  );
  final client = await TlsSocket.connect(
    '127.0.0.1',
    server.port,
    roots: await _roots('p256'),
    onBadCertificate: (failure, _) => true,
    identity: await _identity('p384'),
  );
  addTearDown(client.destroy);
  await expectLater(client.drain<void>(), throwsAlert(.unknownCa));
  expect(await failed.future, isA<TlsFailure>());
}

Future<void> _http() async {
  final socket = await TlsServerSocket.bind(
    '127.0.0.1',
    0,
    identity: await _identity('rsa'),
    protocols: ['http/1.1'],
  );
  final server = HttpServer.listenOn(socket);
  addTearDown(() => server.close(force: true));
  // `HttpServer` does not close a socket that it did not open.
  addTearDown(socket.close);
  server.listen((request) async {
    final length = await request.fold(0, (sum, part) => sum + part.length);
    request.response.write('$length');
    await request.response.close();
  });
  final client = HttpClient(
    context: SecurityContext()..setTrustedCertificates(fileOf('rsa', 'pem')),
  )..badCertificateCallback = (_, _, _) => true;
  addTearDown(() => client.close(force: true));
  for (final length in [3, 1000000]) {
    final request = await client.postUrl(
      Uri.parse('https://127.0.0.1:${server.port}/'),
    );
    request.add(List.filled(length, 7));
    final response = await request.close();
    expect(await utf8.decodeStream(response), '$length');
  }
}

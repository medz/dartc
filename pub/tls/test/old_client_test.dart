/// What a client does otherwise with a server of TLS 1.2.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/connection.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/handshake.dart';
import 'package:tls/src/hello.dart';
import 'package:tls/src/message.dart';
import 'package:tls/src/record.dart';

import 'support/records.dart';
import 'support/server.dart';

TlsClient _client({
  bool allowsTls12 = true,
  void Function(String line)? keyLog,
  int? recordsPerKey,
}) => TlsClient(
  host: 'server.test',
  random: Random(2),
  allowsTls12: allowsTls12,
  keyLog: keyLog,
  recordsPerKey: recordsPerKey,
);

/// Lets [client] and [server] talk until the server waits.
void _talk(TlsClient client, Server server) {
  while (true) {
    final answer = server.take(client.takeOutput());
    if (answer.isEmpty) return;
    client.add(answer);
    expect(client.read(), isNull);
  }
}

/// An open connection.
(TlsClient, OldServer) _open({
  CipherSuite suite = .curveChaCha20,
  int? recordsPerKey,
}) {
  final client = _client(recordsPerKey: recordsPerKey);
  final server = OldServer(suite: suite);
  _talk(client, server);
  client.accept();
  _talk(client, server);
  server.heard.clear();
  return (client, server);
}

void main() {
  group('A handshake of TLS 1.2', _handshake);
  group('A handshake of TLS 1.2', _refusal);
  group('A connection of TLS 1.2', _connection);
}

void _handshake() {
  for (final suite in CipherSuite.values.where((it) => it.signer == .curve)) {
    for (final isBound in [true, false]) {
      test('with ${suite.name}${isBound ? '' : ' and the old secret'}', () {
        final client = _client();
        final server = OldServer(suite: suite, isBound: isBound);
        _talk(client, server);
        expect(client.state, TlsState.judging);
        expect(client.certificates, [serverCertificate]);
        client.accept();
        // The server has not shown yet that it saw the same messages.
        expect(client.state, TlsState.shaking);
        expect(() => client.write(Uint8List(1)), throwsStateError);
        _talk(client, server);
        expect(client.state, TlsState.open);
        client.write(Uint8List.fromList([1, 2]));
        server.take(client.takeOutput());
        expect(server.heard, [
          MessageType.clientHello,
          MessageType.clientKeyExchange,
          'change',
          MessageType.finished,
          [1, 2],
        ]);
        client.add(server.send(ContentType.applicationData, [3]));
        expect(client.read(), [3]);
      });
    }
  }

  test('does not start again because the server wants one', () {
    final client = _client(), server = OldServer();
    client.add(Uint8List.fromList([22, 3, 3, 0, 4, 0, 0, 0, 0]));
    expect(client.read(), isNull);
    _talk(client, server);
    client.accept();
    _talk(client, server);
    expect(client.state, TlsState.open);
  });

  test('is only for who allows it', () {
    final client = _client(allowsTls12: false), server = OldServer();
    expect(() => _talk(client, server), throwsAlert(.protocolVersion));
  });
}

void _refusal() {
  test('says nothing before the verdict', () {
    final client = _client(), server = OldServer();
    _talk(client, server);
    expect(client.takeOutput(), isNull);
    client.reject(const TlsFailure(.unknownCa, 'It is not trusted.'));
    server.take(client.takeOutput());
    expect(server.heard, [MessageType.clientHello, 'alert 48']);
  });

  test('has no certificate for a server that asks for one', () {
    final client = _client(), server = OldServer(asks: true);
    _talk(client, server);
    client.accept();
    _talk(client, server);
    expect(client.state, TlsState.open);
    expect(server.heard, [1, 11, 16, 'change', 20]);
  });

  test('needs a server that does not confuse connections', () {
    for (final extensions in const <Map<int, List<int>>>[
      {},
      {
        Extension.renegotiation: [1, 7],
      },
    ]) {
      final server = OldServer(extensions: extensions);
      expect(() => _talk(_client(), server), throwsAlert(.handshakeFailure));
    }
  });

  test('takes no change of keys at another time', () {
    final change = Uint8List.fromList([20, 3, 3, 0, 1, 1]);
    final early = _client(), server = OldServer();
    early
      ..add(change)
      ..add(server.take(early.takeOutput()));
    expect(early.read, throwsAlert(.unexpectedMessage));
    final late = _open().$1..add(change);
    expect(late.read, throwsAlert(.badRecordMac));
  });

  test('can be written down', () {
    final lines = <String>[], server = OldServer();
    final client = _client(keyLog: lines.add);
    _talk(client, server);
    client.accept();
    expect(lines, [matches(r'^CLIENT_RANDOM [0-9a-f]{64} [0-9a-f]{96}$')]);
  });
}

void _connection() {
  test('ends for both sides at once', () {
    final (client, server) = _open();
    client.add(server.send(ContentType.alert, [1, 0]));
    expect(client.read(), isNull);
    expect(client.hasEnded, isTrue);
    expect(client.isClosed, isTrue);
    server.take(client.takeOutput());
    expect(server.heard, ['alert 0']);
    expect(() => client.write(Uint8List(1)), throwsStateError);
  });

  test('has one key, which AES cannot use for ever', () {
    final (client, server) = _open(suite: .curveAes128, recordsPerKey: 3);
    // The first record was the last message of the handshake.
    client
      ..write(Uint8List(1))
      ..write(Uint8List(1));
    expect(() => client.write(Uint8List(1)), throwsAlert(.internalError));
    server.take(client.takeOutput());
    expect(server.heard, [Uint8List(1), Uint8List(1), 'alert 80']);
    final other = _open(recordsPerKey: 1).$1;
    expect(other.write(Uint8List(1)), 1);
  });

  test('has no second handshake', () {
    final (client, server) = _open();
    final request = message(MessageType.helloRequest, []);
    client
      ..add(server.send(ContentType.handshake, request))
      ..add(server.send(ContentType.applicationData, [1]));
    expect(client.read(), [1]);
    server.take(client.takeOutput());
    expect(server.heard, ['alert 100']);
    // After the end nothing follows, not even that.
    client
      ..close()
      ..add(server.send(ContentType.handshake, request));
    expect(client.read(), isNull);
    server.take(client.takeOutput());
    expect(server.heard, ['alert 100', 'alert 0']);
  });

  test('goes on after a warning, but not after many', () {
    final (client, server) = _open();
    for (var i = 0; i < 32; i++) {
      client.add(server.send(ContentType.alert, [1, 112]));
    }
    expect(client.read(), isNull);
    client.add(server.send(ContentType.alert, [1, 112]));
    expect(client.read, throwsAlert(.unexpectedMessage));
  });

  test('ends with an alert', () {
    final (client, server) = _open();
    client.add(server.send(ContentType.alert, [2, 112]));
    expect(client.read, throwsAlert(.unrecognizedName));
  });
}

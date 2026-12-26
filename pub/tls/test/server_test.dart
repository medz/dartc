import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/message.dart';
import 'package:tls/src/record.dart';
import 'package:tls/tls.dart';

import 'support/records.dart';
import 'support/server.dart';

final _identity = TlsIdentity.der([serverCertificate], serverKey);
final _roots = TlsRoots([Certificate(serverCertificate)]);
final _now = DateTime.utc(2027);

TlsClient _client({
  List<String> protocols = const [],
  TlsIdentity? identity,
  void Function(String line)? keyLog,
  int? recordsPerKey,
}) => TlsClient(
  host: 'server.test',
  protocols: protocols,
  identity: identity,
  random: Random(3),
  keyLog: keyLog,
  recordsPerKey: recordsPerKey,
);

TlsServer _server({
  List<String> protocols = const [],
  bool needsProtocol = true,
  bool asksClient = false,
  bool needsClient = false,
  void Function(String line)? keyLog,
  int? recordsPerKey,
}) => TlsServer(
  identity: _identity,
  protocols: protocols,
  needsProtocol: needsProtocol,
  asksClient: asksClient,
  needsClient: needsClient,
  random: Random(4),
  keyLog: keyLog,
  recordsPerKey: recordsPerKey,
);

/// The texts that [side] got so far.
List<int> _read(TlsConnection side) => [
  for (var text = side.read(); text != null; text = side.read()) ...text,
];

/// Carries what both sides send until neither says more. Gives what each heard.
(List<int>, List<int>) _talk(TlsClient client, TlsServer server) {
  final atClient = <int>[], atServer = <int>[];
  while (true) {
    final asked = client.takeOutput();
    if (asked != null) {
      server.add(asked);
      atServer.addAll(_read(server));
    }
    final answer = server.takeOutput();
    if (answer != null) {
      client.add(answer);
      atClient.addAll(_read(client));
    }
    if (asked == null && answer == null) return (atClient, atServer);
  }
}

/// Opens the connection of both sides.
void _open(TlsClient client, TlsServer server) {
  _talk(client, server);
  expect(client.judge(_roots, now: _now), isNull);
  client.accept();
  _talk(client, server);
}

void main() {
  _connections();
  group('A client', _clients);
  group('A protocol', _protocols);
  test('What a client says first may be anything', _damage);
}

void _connections() {
  test('A connection carries texts both ways', () {
    final client = _client(), server = _server();
    _open(client, server);
    expect(server.state, TlsState.open);
    expect(server.certificates, isEmpty);
    client.write(.fromList([1, 2, 3]));
    server.write(.fromList([4, 5]));
    final (atClient, atServer) = _talk(client, server);
    expect(atServer, [1, 2, 3]);
    expect(atClient, [4, 5]);
    client.close();
    _talk(client, server);
    expect(server.hasEnded, isTrue);
    server.write(.fromList([6]));
    server.close();
    expect(_talk(client, server).$1, [6]);
    expect(client.hasEnded, isTrue);
  });

  test('A connection may arrive byte by byte', () {
    final client = _client(), server = _server();
    void carry(TlsConnection from, TlsConnection to) {
      for (final byte in from.takeOutput() ?? const <int>[]) {
        to.add(.fromList([byte]));
        expect(to.read(), isNull);
      }
    }

    carry(client, server);
    carry(server, client);
    client.accept();
    carry(client, server);
    expect(server.state, TlsState.open);
  });

  test('Both sides write down the same keys', () {
    final atClient = <String>[], atServer = <String>[];
    _open(_client(keyLog: atClient.add), _server(keyLog: atServer.add));
    expect(atServer, hasLength(4));
    expect(atServer, unorderedEquals(atClient));
  });

  test('Both sides change their keys', () {
    final client = _client(recordsPerKey: 3),
        server = _server(recordsPerKey: 2);
    _open(client, server);
    for (var i = 0; i < 20; i++) {
      client.write(.fromList([i]));
      server.write(.fromList([i, i]));
      final (atClient, atServer) = _talk(client, server);
      expect(
        [atClient, atServer],
        [
          [i, i],
          [i],
        ],
      );
    }
  });

  test('A server says nothing before a client does', () {
    final server = _server();
    expect(server.takeOutput(), isNull);
    expect(() => server.write(Uint8List(1)), throwsStateError);
    server
      ..add(
        Unprotected().seal(
          ContentType.handshake,
          message(MessageType.finished, [1]),
        ),
      )
      ..finish();
    expect(server.read, throwsAlert(.unexpectedMessage));
    expect(server.takeOutput(), hasLength(7));
  });
}

void _clients() {
  test('shows who it is', () {
    final client = _client(identity: _identity);
    final server = _server(needsClient: true);
    _talk(client, server);
    client.accept();
    client.write(.fromList([7]));
    expect(_talk(client, server).$2, isEmpty);
    expect(server.state, TlsState.judging);
    expect(server.certificates, [serverCertificate]);
    expect(server.judge(_roots, now: _now), isNull);
    expect(server.judge(TlsRoots([]), now: _now)?.alert, Alert.unknownCa);
    server.accept();
    expect(_read(server), [7]);
  });

  test('may learn that it is not trusted', () {
    final client = _client(identity: _identity);
    final server = _server(asksClient: true);
    _talk(client, server);
    client.accept();
    _talk(client, server);
    server.reject(const TlsFailure(.accessDenied, 'It is somebody else.'));
    client.add(server.takeOutput()!);
    expect(client.read, throwsAlert(.accessDenied));
  });

  test('may not want to tell', () {
    final client = _client(), server = _server(asksClient: true);
    _open(client, server);
    expect(server.state, TlsState.open);
    expect(server.certificates, isEmpty);
  });

  test('has to tell if the server needs it', () {
    final client = _client(), server = _server(needsClient: true);
    _talk(client, server);
    client.accept();
    server.add(client.takeOutput()!);
    expect(server.read, throwsAlert(.certificateRequired));
    client.add(server.takeOutput()!);
    expect(client.read, throwsAlert(.certificateRequired));
  });
}

void _protocols() {
  String? chosen(List<String> theirs, List<String> ours, {bool needs = true}) {
    final client = _client(protocols: theirs);
    final server = _server(protocols: ours, needsProtocol: needs);
    _open(client, server);
    expect(client.protocol, server.protocol);
    return server.protocol;
  }

  test('is the best one of the server', () {
    expect(chosen(['a', 'b', 'c'], ['x', 'c', 'b']), 'c');
  });
  test('is not there unless both sides name some', () {
    expect(chosen(['a'], []), isNull);
    expect(chosen([], ['a']), isNull);
  });
  test('is not there if both have none in common', () {
    expect(chosen(['a'], ['b'], needs: false), isNull);
    expect(() => chosen(['a'], ['b']), throwsAlert(.noApplicationProtocol));
  });
}

/// Changes each byte of a first message, and cuts it at each place.
void _damage() {
  final first = _client(protocols: ['h2']).takeOutput()!;
  final hello = Uint8List.sublistView(first, 9);
  void hear(List<int> body) {
    final server = _server(protocols: ['h2'])
      ..add(
        Unprotected().seal(
          ContentType.handshake,
          message(MessageType.clientHello, body),
        ),
      );
    try {
      server.read();
    } on TlsFailure {
      // Whatever it is, the client learns of it.
      expect(server.takeOutput(), isNotNull);
    }
  }

  for (var i = 0; i < hello.length; i++) {
    for (final change in [1, 0x80, 0xff]) {
      hear(Uint8List.fromList(hello)..[i] ^= change);
    }
    hear(hello.sublist(0, i));
  }
}

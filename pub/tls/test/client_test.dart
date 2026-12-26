import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/connection.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/handshake.dart';
import 'package:tls/src/key_exchange.dart';
import 'package:tls/src/message.dart';
import 'package:tls/src/record.dart';
import 'package:tls/src/roots.dart';

import 'support/records.dart';
import 'support/server.dart';

/// A client whose connection is the same each time.
TlsClient _client({
  List<String> protocols = const [],
  void Function(String line)? keyLog,
  int? recordsPerKey,
}) => TlsClient(
  host: 'server.test',
  protocols: protocols,
  random: Random(2),
  keyLog: keyLog,
  recordsPerKey: recordsPerKey,
);

/// Lets [client] and [server] talk until neither says more. Gives the texts of
/// the server.
List<int> _talk(TlsClient client, Server server) {
  final texts = <int>[];
  while (true) {
    final answer = server.take(client.takeOutput());
    if (answer.isEmpty) return texts;
    client.add(answer);
    texts.addAll(_read(client));
  }
}

/// The texts that [client] got so far.
List<int> _read(TlsClient client) => [
  for (var text = client.read(); text != null; text = client.read()) ...text,
];

/// An open connection.
(TlsClient, NewServer) _open({int? recordsPerKey}) {
  final client = _client(recordsPerKey: recordsPerKey), server = NewServer();
  _talk(client, server);
  client.accept();
  _talk(client, server);
  server.heard.clear();
  return (client, server);
}

/// A question who the client is, with an extension that nobody knows.
final _request = message(MessageType.certificateRequest, [
  0,
  ...sized(2, [0, 13, 0, 4, 0, 2, 4, 3, 0xaa, 0xaa, 0, 0]),
]);

final _roots = TlsRoots([Certificate(serverCertificate)]);
final _now = DateTime.utc(2027);

void main() {
  group('A handshake', _handshake);
  group('Before the verdict', _verdict);
  group('Texts', _texts);
  group('Keys', _keys);
  group('The end', _end);
  group('A server', _server);
}

void _handshake() {
  final suites = CipherSuite.values.where((suite) => suite.signer == null);
  for (final suite in suites) {
    for (final group in Group.values) {
      test('with ${suite.name} and ${group.name}', () {
        final client = _client(),
            server = NewServer(suite: suite, group: group);
        _talk(client, server);
        expect(client.state, TlsState.judging);
        expect(client.certificates, [serverCertificate]);
        expect(client.judge(_roots, now: _now), isNull);
        client.accept();
        expect(client.write(utf8.encode('question')), 8);
        client.add(server.take(client.takeOutput()));
        client.add(server.send(ContentType.applicationData, [1, 2, 3]));
        expect(_read(client), [1, 2, 3]);
        expect(server.heard, [
          MessageType.clientHello,
          'change',
          if (group.curve != null) MessageType.clientHello,
          MessageType.finished,
          utf8.encode('question'),
        ]);
      });
    }
  }

  test('may arrive byte by byte', () {
    final client = _client(), server = NewServer();
    for (final byte in server.take(client.takeOutput())) {
      expect(client.state, TlsState.shaking);
      client.add(Uint8List.fromList([byte]));
      expect(client.read(), isNull);
    }
    expect(client.state, TlsState.judging);
  });

  test('chooses a protocol', () {
    final client = _client(protocols: ['h2', 'http/1.1']);
    final server = NewServer(
      extensions: {
        16: [0, 3, 2, ...'h2'.codeUnits],
      },
    );
    _talk(client, server);
    expect(client.protocol, 'h2');
  });

  test('has no room for too many protocols', () {
    final names = List.filled(200, 'a' * 200);
    expect(() => _client(protocols: names), throwsArgumentError);
  });

  test('has no room for a cookie that is too long', () {
    expect(() => sized(2, Uint8List(1 << 16)), throwsAlert(.internalError));
  });

  test('has no certificate for a server that asks for one', () {
    final client = _client();
    final server = NewServer(before: {MessageType.certificate: _request});
    _talk(client, server);
    client.accept();
    _talk(client, server);
    expect(server.heard, [1, 'change', 11, 20]);
  });
}

void _verdict() {
  test('the end of the network is no failure', () {
    final client = _client(), server = NewServer();
    client
      ..add(server.take(client.takeOutput()))
      ..add(server.send(ContentType.applicationData, [1]))
      ..finish();
    expect(client.read(), isNull);
    client.accept();
    expect(client.read(), [1]);
    expect(client.read, throwsAlert(.closeNotify));
  });

  test('nothing is sent and no text shown', () {
    final client = _client(), server = NewServer();
    client
      ..add(server.take(client.takeOutput()))
      ..add(server.send(ContentType.applicationData, [1, 2, 3]));
    expect(client.read(), isNull);
    expect(client.state, TlsState.judging);
    expect(client.takeOutput(), isNull);
    expect(() => client.write(Uint8List(1)), throwsStateError);
    client.accept();
    expect(client.read(), [1, 2, 3]);
  });

  test('nobody may accept', () {
    expect(_client().accept, throwsStateError);
    expect(() => _client().judge(_roots, now: _now), throwsStateError);
    expect(_open().$1.accept, throwsStateError);
  });

  test('a server that is not the right one learns why', () {
    final client = _client(), server = NewServer();
    _talk(client, server);
    final failure = client.judge(TlsRoots(const []), now: _now)!;
    client.reject(failure);
    expect(client.state, TlsState.failed);
    expect(client.read, throwsAlert(failure.alert));
    _talkLast(client, server);
    expect(server.heard, [1, 'change', 'alert ${failure.alert.code}']);
  });

  test('the client may give up', () {
    final client = _client(), server = NewServer();
    _talk(client, server);
    client.close();
    expect(client.accept, throwsStateError);
    _talkLast(client, server);
    expect(server.heard, [1, 'change', 'alert 90', 'alert 0']);
  });
}

/// Gives [server] what [client] says at last.
void _talkLast(TlsClient client, Server server) {
  server.take(client.takeOutput());
  expect(client.takeOutput(), isNull);
}

void _texts() {
  test('fill records', () {
    final (client, server) = _open();
    final text = Uint8List.fromList([for (var i = 0; i < 40000; i++) i]);
    var at = 0;
    while (at < text.length) {
      at += client.write(Uint8List.sublistView(text, at));
    }
    server.take(client.takeOutput());
    expect(server.heard, hasLength(3));
    expect(server.heard.expand((part) => part as Uint8List), text);
  });

  test('come one record at a time', () {
    final (client, server) = _open();
    client
      ..add(server.send(ContentType.applicationData, [1]))
      ..add(server.send(ContentType.applicationData, []))
      ..add(server.send(ContentType.applicationData, [2]));
    expect(client.read(), [1]);
    expect(client.read(), [2]);
    expect(client.read(), isNull);
  });

  test('may not lie between the parts of a message', () {
    final (client, server) = _open();
    client
      ..add(server.send(ContentType.handshake, [4, 0, 0, 9]))
      ..add(server.send(ContentType.applicationData, [1]));
    expect(client.read, throwsAlert(.unexpectedMessage));
  });
}

void _keys() {
  test('change when the server wants it', () {
    final (client, server) = _open();
    client
      ..add(server.update())
      ..add(server.update(asks: true))
      ..add(server.update(asks: true))
      ..add(server.send(ContentType.applicationData, [1]));
    expect(_read(client), [1]);
    // Only with the next text, and once.
    expect(client.takeOutput(), isNull);
    client
      ..write(Uint8List(1))
      ..write(Uint8List(2));
    server.take(client.takeOutput());
    expect(server.heard, [MessageType.keyUpdate, Uint8List(1), Uint8List(2)]);
  });

  test('change after enough records', () {
    final (client, server) = _open(recordsPerKey: 3);
    for (var i = 0; i < 7; i++) {
      client.write(Uint8List(1));
    }
    server.take(client.takeOutput());
    expect(
      [
        for (final heard in server.heard)
          heard == MessageType.keyUpdate ? 1 : 0,
      ],
      [0, 0, 0, 1, 0, 0, 0, 1, 0],
    );
  });

  test('do not change for ever', () {
    final (client, server) = _open();
    for (var round = 0; round < 3; round++) {
      // Texts of either side show that there is some use.
      client.write(Uint8List(1));
      for (var i = 0; i < 32; i++) {
        client.add(server.update());
      }
      expect(client.read(), isNull);
    }
    client.add(server.update());
    expect(client.read, throwsAlert(.unexpectedMessage));
  });

  test('can be written down', () {
    final lines = <String>[];
    final client = _client(keyLog: lines.add);
    _talk(client, NewServer());
    expect(lines, hasLength(4));
    final random = lines.first.split(' ')[1];
    for (final (i, name) in const [
      'CLIENT_HANDSHAKE_TRAFFIC_SECRET',
      'SERVER_HANDSHAKE_TRAFFIC_SECRET',
      'SERVER_TRAFFIC_SECRET_0',
      'CLIENT_TRAFFIC_SECRET_0',
    ].indexed) {
      expect(lines[i], matches('^$name $random [0-9a-f]{64}\$'));
    }
    expect(random, matches(r'^[0-9a-f]{64}$'));
  });
}

void _end() {
  final last = [1, Alert.closeNotify.code];

  test('of one side is not that of the other', () {
    final (client, server) = _open();
    client.close();
    expect(() => client.write(Uint8List(1)), throwsStateError);
    client.add(server.send(ContentType.applicationData, [1]));
    expect(client.read(), [1]);
    client.add(server.send(ContentType.alert, last));
    expect(client.read(), isNull);
    expect(client.hasEnded, isTrue);
    // What comes after that does not count.
    client
      ..add(Uint8List.fromList([1, 2, 3]))
      ..finish();
    expect(client.read(), isNull);
    _talkLast(client, server);
    expect(server.heard, ['alert 0']);
  });

  test('of the server lets the client go on', () {
    final (client, server) = _open();
    client.add(server.send(ContentType.alert, last));
    expect(client.read(), isNull);
    client
      ..write(Uint8List(1))
      ..close()
      ..close();
    _talkLast(client, server);
    expect(server.heard, [Uint8List(1), 'alert 0']);
  });

  test('may not come from anybody else', () {
    final (client, server) = _open();
    client
      ..add(server.send(ContentType.applicationData, [1]))
      ..finish();
    expect(client.read(), [1]);
    expect(client.read, throwsAlert(.closeNotify));
    expect(client.read, throwsAlert(.closeNotify));
    expect(client.takeOutput(), isNull);
  });

  test('is another one in the middle of a message', () {
    final (client, server) = _open();
    final record = server.send(ContentType.applicationData, [1]);
    client
      ..add(.sublistView(record, 0, record.length - 1))
      ..finish();
    expect(client.read, throwsAlert(.decodeError));
  });

  test('is answered during the handshake too', () {
    final client = TlsClient(host: 'server.test')..takeOutput();
    const end = [ContentType.alert, 3, 3, 0, 2, 1, 0];
    client.add(.fromList(end));
    expect(client.read, throwsAlert(.closeNotify));
    expect(client.takeOutput(), end);
  });

  test('comes with an alert', () {
    final (client, server) = _open();
    client.add(server.send(ContentType.alert, [1, 80]));
    expect(client.read, throwsAlert(.internalError));
    expect(() => client.write(Uint8List(1)), throwsAlert(.internalError));
    expect(client.takeOutput(), isNull);
  });
}

void _server() {
  /// Checks that a client ends the handshake with [server] by [alert].
  void refuses(Server server, Alert alert) {
    final client = _client();
    expect(() => _talk(client, server), throwsAlert(alert));
    _talkLast(client, server);
    expect(server.heard.last, 'alert ${alert.code}');
  }

  test('that does not have the key is found out', () {
    Uint8List broken(Uint8List message, int type) {
      if (message[0] == type) message.last ^= 1;
      return message;
    }

    for (final type in const [
      MessageType.certificateVerify,
      MessageType.finished,
    ]) {
      refuses(
        NewServer(edit: (message) => broken(message, type)),
        .decryptError,
      );
    }
  });

  test('without a certificate is refused', () {
    refuses(NewServer(certificates: const []), .decodeError);
  });

  test('may not say everything', () {
    refuses(NewServer(extensions: {35: []}), .unsupportedExtension);
    refuses(NewServer(extensions: {43: []}), .illegalParameter);
  });

  test('may ask who the client is only in the right way', () {
    final request = message(MessageType.certificateRequest, [
      0,
      ...sized(2, [0, 13, 0, 4, 0, 2, 4, 3, 0, 51, 0, 0]),
    ]);
    refuses(
      NewServer(before: {MessageType.certificate: request}),
      .illegalParameter,
    );
  });

  test('may be somebody who changes what is sent', _damage);
}

/// Whatever a server says, there is no other failure, and what it says before
/// it has a key is part of what it signs.
void _damage() {
  final random = Random(3), seen = <Alert>{};
  for (var i = 0; i < 3000; i++) {
    final type = const [2, 8, 11, 13, 15, 20][random.nextInt(6)];
    final server = NewServer(
      before: {MessageType.certificate: _request},
      edit: (message) =>
          message[0] == type ? _damaged(message, random) : message,
    );
    final client = _client();
    try {
      client
        ..add(server.take(client.takeOutput()))
        ..finish();
      expect(client.read(), isNull);
      expect(client.state, TlsState.judging);
    } on TlsFailure catch (failure) {
      expect(client.state, TlsState.failed);
      seen.add(failure.alert);
    }
  }
  // Not only a record that is damaged, but all that a message can do wrong.
  expect(
    seen,
    containsAll(<Alert>[
      .decodeError,
      .illegalParameter,
      .decryptError,
      .unexpectedMessage,
      .badCertificate,
    ]),
  );
}

/// [message] with some bytes changed, lost or repeated, mostly with a length
/// that fits.
Uint8List _damaged(Uint8List message, Random random) {
  final bytes = [...message];
  final at = random.nextInt(bytes.length);
  switch (random.nextInt(3)) {
    case 0:
      bytes[at] ^= 1 << random.nextInt(8);
    case 1:
      bytes.removeRange(at, min(at + 1 + random.nextInt(9), bytes.length));
    default:
      bytes.insertAll(at, message.skip(random.nextInt(message.length)).take(9));
  }
  if (bytes.length >= messageHeader && random.nextInt(4) > 0) {
    bytes.setRange(1, messageHeader, field(3, bytes.length - messageHeader));
  }
  return Uint8List.fromList(bytes);
}

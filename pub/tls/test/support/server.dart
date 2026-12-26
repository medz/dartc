/// A server that says what a test wants it to.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/curve.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/hello.dart';
import 'package:tls/src/input.dart';
import 'package:tls/src/key_exchange.dart';
import 'package:tls/src/key_schedule.dart';
import 'package:tls/src/message.dart';
import 'package:tls/src/record.dart';
import 'package:tls/src/transcript.dart';

/// The certificate for `server.test`, which its own [_key] signed.
final serverCertificate = base64.decode(
  'MIIBqjCCAVGgAwIBAgIUXtuqPDMNGpUYFXanMr1uu5jCyTQwCgYIKoZIzj0EAwIwFjEUMBIG'
  'A1UEAwwLY2xpZW50LXRlc3QwIBcNMjYxMjI1MTUyMDI0WhgPMjEyNjEyMDExNTIwMjRaMBYx'
  'FDASBgNVBAMMC2NsaWVudC10ZXN0MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEBi7NEqC6'
  'IOgDKv4nRhGpPPedWMCcx3aknibMd38EzJzj8d4LKHS9K2TfFDxXG8COwaIonLiVFm+Byg/I'
  'rMTppKN7MHkwHQYDVR0OBBYEFHzZG6Cl2oeh1FRyOjxQHTJielEKMB8GA1UdIwQYMBaAFHzZ'
  'G6Cl2oeh1FRyOjxQHTJielEKMA8GA1UdEwEB/wQFMAMBAf8wFgYDVR0RBA8wDYILc2VydmVy'
  'LnRlc3QwDgYDVR0PAQH/BAQDAgeAMAoGCCqGSM49BAMCA0cAMEQCIDBYgtrFYKY4uqkJKoFI'
  'h3O4D8q0o3UGzKcEkDSrTbReAiBO2vXFwSbDC5Ju8wWJ6xdJAyND8oUuNvxgeX/riknAdw==',
);

final _key = BigInt.parse(
  'b1db2c0361c43eec612449e500c87a8adef252db925ec0ae3901e3a28b4ae550',
  radix: 16,
);

/// The key of [serverCertificate], as
/// [RFC 5915](https://www.rfc-editor.org/rfc/rfc5915#section-3) writes it.
final serverKey = Uint8List.fromList([
  ...[0x30, 49, 2, 1, 1, 4, 32, ..._bytesOf(_key)],
  ...[0xa0, 10, 6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7],
]);

/// The order of P-256.
final _order = BigInt.parse(
  'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
  radix: 16,
);

Uint8List _bytesOf(BigInt number) => Uint8List.fromList([
  for (var i = 31; i >= 0; i--) (number >> 8 * i).toUnsigned(8).toInt(),
]);

BigInt _numberOf(Iterable<int> bytes) =>
    bytes.fold(.zero, (number, byte) => number << 8 | .from(byte));

/// The signature of [content] by the key of [serverCertificate].
List<int> _sign(Uint8List content, Random random) {
  final once = randomBytes(random, 32);
  final point = Curve.p256.publicKey(once)!;
  final r = _numberOf(point.sublist(1, 33)) % _order;
  final digest = _numberOf((Sha256()..add(content)).close());
  final s = _numberOf(once).modInverse(_order) * (digest + r * _key) % _order;
  List<int> number(BigInt value) {
    final bytes = _bytesOf(value).skipWhile((byte) => byte == 0).toList();
    return [
      2,
      ...sized(1, [if (bytes[0] > 127) 0, ...bytes]),
    ];
  }

  return [
    0x30,
    ...sized(1, [...number(r), ...number(s)]),
  ];
}

/// The server of one connection. It trusts the client, so it reads only what it
/// needs.
abstract base class Server({required final CipherSuite suite}) {
  final _random = Random(1);
  final _said = Transcript();
  final _input = Input(), _messages = Input();
  Protection _reading = Unprotected(), _writing = Unprotected();

  /// The types of messages that arrived, texts, and what else there was.
  final heard = <Object>[];

  /// Takes what the client sends, and gives the answer.
  Uint8List take(Uint8List? bytes) {
    final output = BytesBuilder();
    if (bytes != null) _input.add(bytes);
    for (final record in _all(() => nextRecord(_input, longestText + 2048))) {
      final (type, content) = record[0] == ContentType.changeCipherSpec
          ? Unprotected().open(record)
          : _reading.open(record);
      switch (type) {
        case ContentType.handshake:
          _messages.add(content);
          for (final message in _all(() => nextMessage(_messages))) {
            heard.add(message[0]);
            _hear(message, output);
          }
        case ContentType.applicationData:
          heard.add(content);
        case ContentType.alert:
          heard.add('alert ${content[1]}');
        default:
          heard.add('change');
          _change();
      }
    }
    return output.takeBytes();
  }

  /// What [next] gives until it is null.
  static Iterable<Uint8List> _all(Uint8List? Function() next) sync* {
    for (var bytes = next(); bytes != null; bytes = next()) {
      yield bytes;
    }
  }

  /// Answers [message].
  void _hear(Uint8List message, BytesBuilder output);

  /// Hears that the keys of the client change.
  void _change() {}

  /// The record of [content].
  Uint8List send(int type, List<int> content) =>
      _writing.seal(type, Uint8List.fromList(content));

  /// The record of [message], which is part of the handshake.
  Uint8List _say(Uint8List message) {
    _said.add(message);
    return send(ContentType.handshake, message);
  }
}

/// A server of TLS 1.3.
final class NewServer({
  super.suite = .chaCha20,

  /// The group that the server wants, for which it asks if the client did not
  /// send a key.
  final Group group = .x25519,

  /// What the server puts between its messages, by the type of the one before
  /// which it stands.
  final Map<int, List<int>> before = const {},
  final Map<int, List<int>> extensions = const {},
  final List<List<int>>? certificates,

  /// Changes a message before it goes out.
  final Uint8List Function(Uint8List message)? edit,
}) extends Server {
  late final KeySchedule _schedule = KeySchedule(suite.hash);
  late Uint8List _own, _peer;

  @override
  void _hear(Uint8List hello, BytesBuilder output) {
    switch (hello[0]) {
      case MessageType.clientHello:
        final (session, share) = _read(hello);
        _said.add(hello);
        _said.choose(suite.hash, asksAgain: share == null);
        _greet(session, share, output);
      case MessageType.finished:
        _reading = protectionOf(suite, _peer);
      case MessageType.keyUpdate:
        _peer = nextSecret(suite.hash, _peer);
        _reading = protectionOf(suite, _peer);
      default:
    }
  }

  /// The session of [hello] and the key in it for [group].
  (Uint8List, Uint8List?) _read(Uint8List hello) {
    final fields = FieldReader.of(hello)..take(34);
    final session = fields.list(1);
    fields
      ..list(2)
      ..list(1);
    final shares = FieldReader(fields.extensions()[Extension.keyShare]!)
        .part(2);
    while (!shares.isEmpty) {
      final code = shares.number(2), key = shares.list(2);
      if (code == group.code) return (session, key);
    }
    return (session, null);
  }

  void _greet(Uint8List session, Uint8List? key, BytesBuilder output) {
    final share = key == null ? null : KeyShare.answer(group, key, _random)!;
    final answer = message(MessageType.serverHello, [
      ...[3, 3],
      ...key == null ? askAgain : randomBytes(_random, 32),
      ...sized(1, session),
      ...field(2, suite.code),
      0,
      ...sized(2, [
        ...[...field(2, Extension.supportedVersions), 0, 2, 3, 4],
        ...field(2, Extension.keyShare),
        ...sized(2, [
          ...field(2, group.code),
          if (share != null) ...sized(2, share.$1),
        ]),
      ]),
    ]);
    output.add(_message(answer));
    if (share == null) return;
    _schedule.mix(share.$2);
    _own = _schedule.derive('s hs traffic', _said.digest);
    _peer = _schedule.derive('c hs traffic', _said.digest);
    _writing = protectionOf(suite, _own);
    _reading = protectionOf(suite, _peer);
    output.add(const [20, 3, 3, 0, 1, 1]);
    _prove().forEach(output.add);
    _schedule.mix();
    _own = _schedule.derive('s ap traffic', _said.digest);
    _peer = _schedule.derive('c ap traffic', _said.digest);
    _writing = protectionOf(suite, _own);
  }

  /// The messages after the keys.
  Iterable<Uint8List> _prove() sync* {
    yield _message(
      message(
        MessageType.encryptedExtensions,
        sized(2, [
          for (final MapEntry(:key, :value) in extensions.entries) ...[
            ...field(2, key),
            ...sized(2, value),
          ],
        ]),
      ),
    );
    yield _message(
      message(MessageType.certificate, [
        0,
        ...sized(3, [
          for (final bytes in certificates ?? [serverCertificate]) ...[
            ...sized(3, bytes),
            ...[0, 0],
          ],
        ]),
      ]),
    );
    final content = Uint8List.fromList([
      ...List.filled(64, 0x20),
      ...'TLS 1.3, server CertificateVerify\u0000'.codeUnits,
      ..._said.digest,
    ]);
    yield _message(
      message(MessageType.certificateVerify, [
        ...[4, 3],
        ...sized(2, _sign(content, _random)),
      ]),
    );
    yield _message(
      message(MessageType.finished, finishedOf(suite.hash, _own, _said.digest)),
    );
  }

  /// The records of [message], after what the test wants before it.
  Uint8List _message(Uint8List message) {
    final output = BytesBuilder();
    if (before[message[0]] case final other?) {
      output.add(_message(Uint8List.fromList(other)));
    }
    final edited = edit?.call(message) ?? message;
    output.add(_say(edited));
    return output.takeBytes();
  }

  /// Takes a new key, and asks for one of the client if [asks].
  Uint8List update({bool asks = false}) {
    final record = send(
      ContentType.handshake,
      message(MessageType.keyUpdate, [asks ? 1 : 0]),
    );
    _own = nextSecret(suite.hash, _own);
    _writing = protectionOf(suite, _own);
    return record;
  }
}

/// A server of TLS 1.2, on P-256.
final class OldServer({
  super.suite = .curveChaCha20,

  /// Whether the main secret follows from all that both sides said.
  final bool isBound = true,

  /// What the server says besides that.
  final Map<int, List<int>> extensions = const {
    Extension.renegotiation: [0],
  },

  /// Whether the server wants to know who the client is.
  final bool asks = false,
}) extends Server {
  final _group = Group.p256;
  late final _share = KeyShare(_group, _random);
  late final Uint8List _clientRandom, _serverRandom, _secret;
  late final Protection _nextReading, _nextWriting;

  @override
  void _hear(Uint8List hello, BytesBuilder output) {
    final fields = FieldReader.of(hello);
    switch (hello[0]) {
      case MessageType.clientHello:
        _said
          ..add(hello)
          ..choose(suite.hash, asksAgain: false);
        _clientRandom = (fields..take(2)).take(32);
        _greet().forEach(output.add);
      case MessageType.clientKeyExchange:
        _said.add(hello);
        _agree(_share.secret(fields.list(1))!);
      case MessageType.finished:
        _said.add(hello);
        output
          ..add(const [20, 3, 3, 0, 1, 1])
          ..add(_finish());
      default:
        _said.add(hello);
    }
  }

  Iterable<Uint8List> _greet() sync* {
    _serverRandom = randomBytes(_random, 32);
    yield _say(
      message(MessageType.serverHello, [
        ...[3, 3],
        ..._serverRandom,
        0,
        ...field(2, suite.code),
        0,
        ...sized(2, [
          for (final MapEntry(:key, :value) in {
            ...extensions,
            if (isBound) Extension.mainSecret: const <int>[],
          }.entries) ...[...field(2, key), ...sized(2, value)],
        ]),
      ]),
    );
    yield _say(
      message(MessageType.certificate, sized(3, sized(3, serverCertificate))),
    );
    final parameters = [
      3,
      ...field(2, _group.code),
      ...sized(1, _share.public),
    ];
    final content = [..._clientRandom, ..._serverRandom, ...parameters];
    yield _say(
      message(MessageType.serverKeyExchange, [
        ...parameters,
        ...[4, 3],
        ...sized(2, _sign(Uint8List.fromList(content), _random)),
      ]),
    );
    if (asks) {
      yield _say(
        message(MessageType.certificateRequest, [
          ...sized(1, [64]),
          ...sized(2, [4, 3]),
          ...sized(2, []),
        ]),
      );
    }
    yield _say(message(MessageType.serverHelloDone, []));
  }

  void _agree(Uint8List shared) {
    _secret = expand12(
      suite.hash,
      shared,
      isBound ? 'extended master secret' : 'master secret',
      isBound
          ? _said.digest
          : Uint8List.fromList([..._clientRandom, ..._serverRandom]),
      48,
    );
    final (reading, writing) = protections12(
      suite,
      _secret,
      _clientRandom,
      _serverRandom,
    );
    _nextReading = reading;
    _nextWriting = writing;
  }

  @override
  void _change() => _reading = _nextReading;

  Uint8List _finish() {
    _writing = _nextWriting;
    return _say(
      message(
        MessageType.finished,
        expand12(suite.hash, _secret, 'server finished', _said.digest, 12),
      ),
    );
  }
}

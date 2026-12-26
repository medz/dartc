/// The handshake of TLS 1.3 after both first messages.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4)
library;

import 'dart:typed_data';

import 'channel.dart';
import 'failure.dart';
import 'handshake.dart';
import 'hello.dart';
import 'hmac.dart';
import 'key_schedule.dart';
import 'message.dart';
import 'public_key.dart';
import 'signature.dart';

/// What a side waits for.
enum _Step() {
  extensions,
  certificate,
  proof,
  finished,
  verdict,
  nothing,
}

/// What a side does after the server chose [suite] of TLS 1.3.
sealed class Handshake13(
  super.channel,
  super.said,
  super.suite,

  /// What both sides share, which this overwrites.
  Uint8List shared, {
  required super.log,
  required super.identity,
  required super.random,
  super.protocol,

  /// How many records to protect with one key.
  required final int _recordsPerKey,
}) extends Handshake {
  final KeySchedule _schedule = KeySchedule(suite.hash)..mix(shared);

  /// What the keys of each side come from.
  late Uint8List _own, _peer;

  /// What the next keys come from, those for texts.
  Uint8List? _next;
  late _Step _step = _start;

  /// Whether the other side wants this one to have a new key.
  var _owesUpdate = false;

  this {
    shared.fillRange(0, shared.length, 0);
    final client = _secret('c hs traffic', 'CLIENT_HANDSHAKE_TRAFFIC_SECRET');
    final server = _secret('s hs traffic', 'SERVER_HANDSHAKE_TRAFFIC_SECRET');
    _own = _isClient ? client : server;
    _peer = _isClient ? server : client;
    channel
      // An alert about what follows the message of the server has the new key.
      ..changeWriting(protectionOf(suite, _own))
      ..changeReading(protectionOf(suite, _peer));
  }

  bool get _isClient;

  /// What this side waits for first.
  _Step get _start;

  Uint8List _secret(String label, String name) {
    final secret = _schedule.derive(label, said.digest);
    log(name, secret);
    return secret;
  }

  /// Goes on to the secrets for texts, those of the client and of the server.
  (Uint8List, Uint8List) _secretsForTexts() {
    _schedule.mix();
    final server = _secret('s ap traffic', 'SERVER_TRAFFIC_SECRET_0');
    final client = _secret('c ap traffic', 'CLIENT_TRAFFIC_SECRET_0');
    _schedule.clear();
    return (client, server);
  }

  @override
  TlsState get state => switch (_step) {
    .verdict => .judging,
    .nothing => .open,
    _ => .shaking,
  };

  @override
  void take(Uint8List message) {
    if (_step == .nothing) return _takeLater(message);
    final fields = FieldReader.of(message);
    if (_step == .finished && message[0] == MessageType.finished) {
      final code = finishedOf(suite.hash, _peer, said.digest);
      if (!isSameCode(code, Uint8List.sublistView(message, messageHeader))) {
        throw changedHandshake;
      }
      said.add(message);
      return _finish();
    }
    _takeEarly(message[0], fields);
    said.add(message);
  }

  /// Takes the [fields] of a message before the last one of the other side.
  void _takeEarly(int type, FieldReader fields);

  /// Goes on after the last message of the other side.
  void _finish();

  void _takeLater(Uint8List message) {
    switch (message[0]) {
      case MessageType.newSessionTicket when _isClient:
        // It would make a later connection shorter, which this side does not
        // do.
        return;
      case MessageType.keyUpdate:
        _update(FieldReader.of(message));
      default:
        throw unexpected;
    }
  }

  /// Reads the texts of the other side with [secret].
  void _readTexts(Uint8List secret) {
    _peer.fillRange(0, _peer.length, 0);
    _peer = secret;
    channel
      ..changeReading(protectionOf(suite, _peer))
      ..dropsChanges = false;
  }

  /// Writes texts with [secret].
  void _writeTexts(Uint8List secret) {
    _own.fillRange(0, _own.length, 0);
    _own = secret;
    channel.changeWriting(protectionOf(suite, _own));
  }

  /// The certificates in [fields], each with what [check] takes.
  static List<Uint8List> _certificatesIn(
    FieldReader fields,
    void Function(Map<int, Uint8List> extensions) check,
  ) {
    // Only a request after the handshake has a context.
    if (fields.list(1).isNotEmpty) throw Handshake.wrong;
    final list = fields.part(3), found = <Uint8List>[];
    fields.close();
    while (!list.isEmpty) {
      found.add(list.list(3));
      check(list.extensions());
    }
    return found;
  }

  /// Tells who this side is by a signature of [kind], or that it does not tell.
  void _introduce((int, SignatureAlgorithm)? kind) {
    // Without a context, and without extensions.
    say(MessageType.certificate, [
      0,
      ...sized(3, [
        if (kind != null)
          for (final bytes in identity!.certificates) ...[
            ...sized(3, bytes),
            ...[0, 0],
          ],
      ]),
    ]);
    if (kind == null) return;
    final content = _signed(byClient: _isClient);
    say(MessageType.certificateVerify, proofOf(kind, content));
  }

  /// What a side signs.
  Uint8List _signed({required bool byClient}) => Uint8List.fromList([
    ...List.filled(64, 0x20),
    ...'TLS 1.3, ${byClient ? 'client' : 'server'} CertificateVerify'.codeUnits,
    0,
    ...said.digest,
  ]);

  void _checkProof(FieldReader fields) =>
      checkSignature(fields, signerKey, _signed(byClient: !_isClient));

  void _sayFinished() =>
      say(MessageType.finished, finishedOf(suite.hash, _own, said.digest));

  /// Takes a new key of the other side.
  void _update(FieldReader fields) {
    final request = fields.number(1);
    fields.close();
    if (request > 1) throw Handshake.wrong;
    channel.countIdle();
    _peer = nextSecret(suite.hash, _peer);
    channel.changeReading(protectionOf(suite, _peer));
    if (request == 1) _owesUpdate = true;
  }

  @override
  void prepareText() {
    if (!_owesUpdate && channel.written < _recordsPerKey) return;
    _owesUpdate = false;
    _own = nextSecret(suite.hash, _own);
    channel
      ..sendMessage(message(MessageType.keyUpdate, [0]))
      ..changeWriting(protectionOf(suite, _own));
  }

  @override
  void clear() {
    _schedule.clear();
    for (final secret in [_own, _peer, ?_next]) {
      secret.fillRange(0, secret.length, 0);
    }
  }
}

final class ClientHandshake13(
  super.channel,
  super.said,
  @override final ClientHello hello,
  super.suite,
  super.shared, {
  required super.log,
  required super.identity,
  required super.random,
  required super.recordsPerKey,
}) extends Handshake13 with OfClient {
  @override
  bool get _isClient => true;

  @override
  _Step get _start => .extensions;

  @override
  void _takeEarly(int type, FieldReader fields) {
    switch ((_step, type)) {
      case (.extensions, MessageType.encryptedExtensions):
        takeExtensions(fields.extensions(), const {Extension.supportedGroups});
        fields.close();
        _step = .certificate;
      case (.certificate, MessageType.certificateRequest) when wanted == null:
        if (fields.list(1).isNotEmpty) throw Handshake.wrong;
        final extensions = fields.extensions();
        fields.close();
        hello.check(extensions, const {
          Extension.signatureAlgorithms,
        }, ignoresOthers: true);
        final kinds = extensions[Extension.signatureAlgorithms];
        if (kinds == null) {
          throw const TlsFailure(
            .missingExtension,
            'The server does not say which signatures it knows.',
          );
        }
        final list = FieldReader(kinds);
        wanted = list.list(2);
        list.close();
      case (.certificate, MessageType.certificate):
        keepCertificates(
          Handshake13._certificatesIn(
            fields,
            (extensions) => hello.check(extensions, const {}),
          ),
        );
        _step = .proof;
      case (.proof, MessageType.certificateVerify):
        _checkProof(fields);
        _step = .finished;
      default:
        throw unexpected;
    }
  }

  @override
  void _finish() {
    final (client, server) = _secretsForTexts();
    _next = client;
    _readTexts(server);
    _step = .verdict;
  }

  @override
  void accept() {
    if (wanted != null) _introduce(kindOfProof(isOld: false));
    _sayFinished();
    _writeTexts(_next!);
    _step = .nothing;
  }
}

final class ServerHandshake13(
  super.channel,
  super.said,
  super.suite,
  super.shared, {
  required super.log,
  required super.identity,
  required super.random,
  required super.recordsPerKey,

  /// How this side signs.
  required (int, SignatureAlgorithm) kind,
  @override required final ClientWish? wish,
  super.protocol,
}) extends Handshake13 with OfServer {
  this {
    say(
      MessageType.encryptedExtensions,
      sized(2, [
        if (protocol case final name?)
          ...extension(Extension.protocols, sized(2, sized(1, name))),
      ]),
    );
    if (wish case final wish?) {
      final names = [for (final name in wish.authorities) ...sized(2, name)];
      say(MessageType.certificateRequest, [
        0,
        ...sized(2, [
          ...extension(
            Extension.signatureAlgorithms,
            sized(2, [for (final kind in signatureKinds) ...field(2, kind)]),
          ),
          if (names.isNotEmpty)
            ...extension(Extension.authorities, sized(2, names)),
        ]),
      ]);
    }
    _introduce(kind);
    _sayFinished();
    final (client, server) = _secretsForTexts();
    _next = client;
    _writeTexts(server);
  }

  @override
  bool get _isClient => false;

  @override
  _Step get _start => wish == null ? .finished : .certificate;

  @override
  void _takeEarly(int type, FieldReader fields) {
    switch ((_step, type)) {
      case (.certificate, MessageType.certificate):
        final found = Handshake13._certificatesIn(fields, (extensions) {
          if (extensions.isEmpty) return;
          throw const TlsFailure(
            .unsupportedExtension,
            'The client answers what nobody asked.',
          );
        });
        _step = takeCertificates(found, .certificateRequired)
            ? .proof
            : .finished;
      case (.proof, MessageType.certificateVerify):
        _checkProof(fields);
        _step = .finished;
      default:
        throw unexpected;
    }
  }

  @override
  void _finish() {
    _readTexts(_next!);
    _step = certificates.isEmpty ? .nothing : .verdict;
  }

  @override
  void accept() => _step = .nothing;
}

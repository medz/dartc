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
import 'signature.dart';

/// What a client waits for.
enum _Step() {
  extensions,
  certificate,
  proof,
  finished,
  verdict,
  nothing,
}

/// The part of a client after the server chose [suite].
final class Handshake13(
  super.channel,
  super.said,
  super.hello,
  super.suite,

  /// What both sides share, which this overwrites.
  Uint8List shared, {
  required super.log,
  required super.identity,
  required super.random,

  /// How many records to protect with one key.
  required final int _recordsPerKey,
}) extends Handshake {
  final KeySchedule _schedule = KeySchedule(suite.hash)..mix(shared);

  /// What the keys of each side come from.
  late Uint8List _own, _peer;

  /// What the keys for the texts of this side come from.
  Uint8List? _next;
  var _step = _Step.extensions;

  /// Whether the server wants this side to have a new key.
  var _owesUpdate = false;

  this {
    shared.fillRange(0, shared.length, 0);
    _own = _secret('c hs traffic', 'CLIENT_HANDSHAKE_TRAFFIC_SECRET');
    _peer = _secret('s hs traffic', 'SERVER_HANDSHAKE_TRAFFIC_SECRET');
    channel
      // An alert about what follows the message of the server has the new key.
      ..changeWriting(protectionOf(suite, _own))
      ..changeReading(protectionOf(suite, _peer));
  }

  Uint8List _secret(String label, String name) {
    final secret = _schedule.derive(label, said.digest);
    log(name, secret);
    return secret;
  }

  @override
  TlsState get state => switch (_step) {
    .verdict => .judging,
    .nothing => .open,
    _ => .shaking,
  };

  @override
  void take(Uint8List message) {
    final fields = FieldReader.of(message);
    switch ((_step, message[0])) {
      case (.extensions, MessageType.encryptedExtensions):
        takeExtensions(fields.extensions(), const {Extension.supportedGroups});
        fields.close();
        _step = .certificate;
      case (.certificate, MessageType.certificateRequest) when wanted == null:
        // Only a request after the handshake has a context.
        if (fields.list(1).isNotEmpty) throw _wrong;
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
        _takeCertificates(fields);
        _step = .proof;
      case (.proof, MessageType.certificateVerify):
        checkSignature(fields, signerKey, _signed('server'));
        _step = .finished;
      case (.finished, MessageType.finished):
        _finish(message);
        return;
      case (.nothing, MessageType.newSessionTicket):
        // It would make a later connection shorter, which this side does not
        // do.
        return;
      case (.nothing, MessageType.keyUpdate):
        _update(fields);
        return;
      default:
        throw unexpected;
    }
    said.add(message);
  }

  void _takeCertificates(FieldReader fields) {
    if (fields.list(1).isNotEmpty) throw _wrong;
    final list = fields.part(3), found = <Uint8List>[];
    fields.close();
    while (!list.isEmpty) {
      found.add(list.list(3));
      hello.check(list.extensions(), const {});
    }
    keepCertificates(found);
  }

  /// What the [side] signs.
  Uint8List _signed(String side) => Uint8List.fromList([
    ...List.filled(64, 0x20),
    ...'TLS 1.3, $side CertificateVerify'.codeUnits,
    0,
    ...said.digest,
  ]);

  /// Checks that the server saw the same messages, and goes on to the keys for
  /// texts.
  void _finish(Uint8List message) {
    final code = finishedOf(suite.hash, _peer, said.digest);
    if (!isSameCode(code, Uint8List.sublistView(message, messageHeader))) {
      throw changedHandshake;
    }
    said.add(message);
    _schedule.mix();
    _peer.fillRange(0, _peer.length, 0);
    _peer = _secret('s ap traffic', 'SERVER_TRAFFIC_SECRET_0');
    _next = _secret('c ap traffic', 'CLIENT_TRAFFIC_SECRET_0');
    _schedule.clear();
    channel
      ..changeReading(protectionOf(suite, _peer))
      ..dropsChanges = false;
    _step = .verdict;
  }

  @override
  void accept() {
    if (wanted != null) _introduce();
    final code = finishedOf(suite.hash, _own, said.digest);
    _own.fillRange(0, _own.length, 0);
    _own = _next!;
    channel
      ..sendMessage(message(MessageType.finished, code))
      ..changeWriting(protectionOf(suite, _own));
    _step = .nothing;
  }

  /// Tells who the client is, or that it does not tell.
  void _introduce() {
    final kind = kindOfProof(isOld: false);
    void send(int type, List<int> content) {
      final bytes = message(type, content);
      said.add(bytes);
      channel.sendMessage(bytes);
    }

    // Without a context, and without extensions.
    send(MessageType.certificate, [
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
    send(MessageType.certificateVerify, proofOf(kind, _signed('client')));
  }

  /// Takes a new key of the server.
  void _update(FieldReader fields) {
    final request = fields.number(1);
    fields.close();
    if (request > 1) throw _wrong;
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

  static const _wrong = TlsFailure(
    .illegalParameter,
    'The server said something that makes no sense.',
  );
}

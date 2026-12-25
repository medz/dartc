/// The handshake of TLS 1.3 after both first messages.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4)
library;

import 'dart:typed_data';

import 'certificate.dart';
import 'channel.dart';
import 'cipher_suite.dart';
import 'failure.dart';
import 'hello.dart';
import 'hmac.dart';
import 'key_schedule.dart';
import 'message.dart';
import 'signature.dart';
import 'transcript.dart';

/// What a client waits for.
enum _Step() {
  extensions,
  certificate,
  proof,
  finished,
  verdict,
  nothing,
}

/// The part of a client after the server chose [_suite].
final class Handshake13(
  final Channel _channel,
  final Transcript _said,
  final ClientHello _hello,
  final CipherSuite _suite,

  /// What both sides share, which this overwrites.
  Uint8List shared, {

  /// Gets each secret with its name, for those who want to read along.
  required final void Function(String label, Uint8List secret) _log,

  /// How many records to protect with one key.
  required final int _recordsPerKey,
}) {
  final KeySchedule _schedule = KeySchedule(_suite.hash)..mix(shared);

  /// What the keys of each side come from.
  late Uint8List _own, _peer;

  /// What the keys for the texts of this side come from.
  Uint8List? _next;
  var _step = _Step.extensions;

  /// Whether the server wants to know who the client is.
  var _isAsked = false;

  /// Whether the server wants this side to have a new key.
  var _owesUpdate = false;

  /// The protocol that the server chose of those that the client may speak.
  Uint8List? protocol;

  /// The certificates of the server, its own first.
  var certificates = const <Uint8List>[];
  late final Certificate leaf;

  this {
    shared.fillRange(0, shared.length, 0);
    _own = _secret('c hs traffic', 'CLIENT_HANDSHAKE_TRAFFIC_SECRET');
    _peer = _secret('s hs traffic', 'SERVER_HANDSHAKE_TRAFFIC_SECRET');
    _channel
      // An alert about what follows the message of the server has the new key.
      ..changeWriting(protectionOf(_suite, _own))
      ..changeReading(protectionOf(_suite, _peer));
  }

  Uint8List _secret(String label, String name) {
    final secret = _schedule.derive(label, _said.digest);
    _log(name, secret);
    return secret;
  }

  /// Whether the server has shown that it has the key of [leaf], and somebody
  /// has to say whether that is enough.
  bool get isJudging => _step == .verdict;

  /// Takes the next [message] of the server.
  void take(Uint8List message) {
    final fields = FieldReader.of(message);
    switch ((_step, message[0])) {
      case (.extensions, MessageType.encryptedExtensions):
        _takeExtensions(fields.extensions());
        fields.close();
        _step = .certificate;
      case (.certificate, MessageType.certificateRequest) when !_isAsked:
        _isAsked = true;
        // Only a request after the handshake has a context.
        if (fields.list(1).isNotEmpty) throw _wrong;
        final wanted = fields.extensions();
        fields.close();
        _hello.check(wanted, const {
          Extension.signatureAlgorithms,
        }, ignoresOthers: true);
        if (!wanted.containsKey(Extension.signatureAlgorithms)) {
          throw const TlsFailure(
            .missingExtension,
            'The server does not say which signatures it knows.',
          );
        }
      case (.certificate, MessageType.certificate):
        _takeCertificates(fields);
        _step = .proof;
      case (.proof, MessageType.certificateVerify):
        final key = leaf.key;
        if (key == null || !leaf.maySign) {
          throw const TlsFailure(
            .unsupportedCertificate,
            'The key of the server is weak, not known or not for signatures.',
          );
        }
        checkSignature(fields, key, _signed());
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
    _said.add(message);
  }

  void _takeExtensions(Map<int, Uint8List> extensions) {
    _hello.check(extensions, {
      Extension.serverName,
      Extension.supportedGroups,
      Extension.protocols,
    });
    if (extensions[Extension.serverName]?.isNotEmpty ?? false) {
      throw malformedMessage;
    }
    if (extensions[Extension.protocols] case final bytes?) {
      protocol = _hello.chosenProtocol(bytes);
    }
  }

  void _takeCertificates(FieldReader fields) {
    if (fields.list(1).isNotEmpty) throw _wrong;
    final list = fields.part(3), found = <Uint8List>[];
    fields.close();
    while (!list.isEmpty) {
      found.add(list.list(3));
      _hello.check(list.extensions(), const {});
    }
    if (found.isEmpty) throw malformedMessage;
    leaf = Certificate(found.first);
    certificates = found;
  }

  /// What the server signs.
  Uint8List _signed() {
    const context = 'TLS 1.3, server CertificateVerify';
    return Uint8List.fromList([
      ...List.filled(64, 0x20),
      ...context.codeUnits,
      0,
      ..._said.digest,
    ]);
  }

  /// Checks that the server saw the same messages, and goes on to the keys for
  /// texts.
  void _finish(Uint8List message) {
    final code = finishedOf(_suite.hash, _peer, _said.digest);
    if (!isSameCode(code, Uint8List.sublistView(message, messageHeader))) {
      throw const TlsFailure(
        .decryptError,
        'Somebody changed what both sides said.',
      );
    }
    _said.add(message);
    _schedule.mix();
    _peer.fillRange(0, _peer.length, 0);
    _peer = _secret('s ap traffic', 'SERVER_TRAFFIC_SECRET_0');
    _next = _secret('c ap traffic', 'CLIENT_TRAFFIC_SECRET_0');
    _schedule.clear();
    _channel
      ..changeReading(protectionOf(_suite, _peer))
      ..dropsChanges = false;
    _step = .verdict;
  }

  /// Ends the handshake with a server that is to be trusted.
  void accept() {
    if (_isAsked) {
      // No context and no certificate.
      final none = message(MessageType.certificate, [0, ...sized(3, [])]);
      _said.add(none);
      _channel.sendMessage(none);
    }
    final code = finishedOf(_suite.hash, _own, _said.digest);
    _own.fillRange(0, _own.length, 0);
    _own = _next!;
    _channel
      ..sendMessage(message(MessageType.finished, code))
      ..changeWriting(protectionOf(_suite, _own));
    _step = .nothing;
  }

  /// Takes a new key of the server.
  void _update(FieldReader fields) {
    final request = fields.number(1);
    fields.close();
    if (request > 1) throw _wrong;
    _channel.countIdle();
    _peer = nextSecret(_suite.hash, _peer);
    _channel.changeReading(protectionOf(_suite, _peer));
    if (request == 1) _owesUpdate = true;
  }

  /// Takes a new key for this side before the next text, if it is time.
  void prepareText() {
    if (!_owesUpdate && _channel.written < _recordsPerKey) return;
    _owesUpdate = false;
    _own = nextSecret(_suite.hash, _own);
    _channel
      ..sendMessage(message(MessageType.keyUpdate, [0]))
      ..changeWriting(protectionOf(_suite, _own));
  }

  /// Overwrites the secrets.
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

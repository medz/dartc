/// The handshake of TLS 1.2 after both first messages.
/// [RFC 5246](https://www.rfc-editor.org/rfc/rfc5246#section-7.4),
/// [RFC 8422](https://www.rfc-editor.org/rfc/rfc8422)
library;

import 'dart:typed_data';

import 'channel.dart';
import 'failure.dart';
import 'handshake.dart';
import 'hello.dart';
import 'hmac.dart';
import 'key_exchange.dart';
import 'key_schedule.dart';
import 'message.dart';
import 'record.dart';
import 'signature.dart';

/// What a client waits for.
enum _Step() {
  certificate,
  keyExchange,
  done,
  verdict,
  change,
  finished,
  nothing,
}

/// The part of a client after the server chose TLS 1.2 by its answer.
final class Handshake12(
  super.channel,
  super.said,
  super.hello,
  super.suite,
  final ServerHello _answer, {

  /// The key that the client offered to servers of TLS 1.3.
  required final KeyShare _offered,
  required super.random,
  required super.log,
  required super.identity,

  /// How many records to protect with the key of AES-GCM.
  required final int _recordsPerKey,
}) extends Handshake {
  var _step = _Step.certificate;

  /// The key of this side, and what the server gave for it.
  late final KeyShare _share;
  late final Uint8List _public;

  /// What all keys come from.
  late final Uint8List _secret;
  Protection? _reading;

  /// Whether the server takes certificates with such a key as the client has.
  var _takesKey = false;

  this {
    final extensions = _answer.extensions;
    takeExtensions(extensions, const {
      Extension.supportedGroups,
      Extension.pointFormats,
      Extension.mainSecret,
      Extension.renegotiation,
    });
    // A server without it might continue the connection of somebody else.
    // https://www.rfc-editor.org/rfc/rfc9325#section-3.5
    final renegotiation = extensions[Extension.renegotiation];
    if (renegotiation == null ||
        renegotiation.length != 1 ||
        renegotiation[0] != 0) {
      throw const TlsFailure(
        .handshakeFailure,
        'The server may confuse connections.',
      );
    }
    if (extensions[Extension.pointFormats] case final bytes?) {
      final fields = FieldReader(bytes), formats = fields.list(1);
      fields.close();
      if (!formats.contains(0)) throw _wrong;
    }
    if (extensions[Extension.mainSecret]?.isNotEmpty ?? false) {
      throw malformedMessage;
    }
    channel.expectChange();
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
      case (_, MessageType.helloRequest):
        // It wants another handshake, and is no part of this one.
        fields.close();
        channel.countIdle();
        if (_step == .nothing) channel.sendAlert(.noRenegotiation);
        return;
      case (.certificate, MessageType.certificate):
        final list = fields.part(3), found = <Uint8List>[];
        fields.close();
        while (!list.isEmpty) {
          found.add(list.list(3));
        }
        keepCertificates(found);
        _step = .keyExchange;
      case (.keyExchange, MessageType.serverKeyExchange):
        _exchange(message, fields);
        _step = .done;
      case (.done, MessageType.certificateRequest) when wanted == null:
        // Kinds of certificates and of signatures, and who may sign.
        final kinds = fields.list(1);
        if (kinds.isEmpty) throw malformedMessage;
        wanted = fields.list(2);
        fields
          ..list(2)
          ..close();
        const rsa = 1, curve = 64;
        _takesKey = kinds.contains(identity?.key.curve == null ? rsa : curve);
      case (.done, MessageType.serverHelloDone):
        fields.close();
        _step = .verdict;
      case (.finished, MessageType.finished):
        _checkFinished(message, 'server finished');
        _step = .nothing;
      default:
        throw unexpected;
    }
    said.add(message);
  }

  /// Takes the key of the server, which the key of its certificate signed.
  void _exchange(Uint8List message, FieldReader fields) {
    const named = 3;
    final kind = fields.number(1), code = fields.number(2);
    _public = Uint8List.fromList(fields.list(1));
    final group = Group.values.where((group) => group.code == code).firstOrNull;
    if (kind != named || group == null) throw _wrong;
    final key = signerKey;
    if ((key.curve == null) != (suite.signer == .rsa)) {
      throw const TlsFailure(
        .illegalParameter,
        'The certificate of the server does not fit the cipher.',
      );
    }
    final length = 1 + 2 + 1 + _public.length;
    final content = Uint8List.fromList([
      ...hello.random,
      ..._answer.random,
      ...Uint8List.sublistView(message, messageHeader, messageHeader + length),
    ]);
    checkSignature(fields, key, content, isOld: true);
    if (group == _offered.group) {
      _share = _offered;
    } else {
      _offered.clear();
      _share = KeyShare(group, random);
    }
  }

  @override
  void accept() {
    final kind = _takesKey ? kindOfProof(isOld: true) : null;
    if (wanted != null) {
      _send(
        MessageType.certificate,
        sized(3, [
          if (kind != null)
            for (final bytes in identity!.certificates) ...sized(3, bytes),
        ]),
      );
    }
    final secret = _share.secret(_public);
    if (secret == null) throw _wrong;
    _send(MessageType.clientKeyExchange, sized(1, _share.public));
    _share.clear();
    // With all that both sides said, no other connection has the same secret.
    // https://www.rfc-editor.org/rfc/rfc7627
    final isBound = _answer.extensions.containsKey(Extension.mainSecret);
    _secret = expand12(
      suite.hash,
      secret,
      isBound ? 'extended master secret' : 'master secret',
      isBound
          ? said.digest
          : Uint8List.fromList([...hello.random, ..._answer.random]),
      48,
    );
    secret.fillRange(0, secret.length, 0);
    log('CLIENT_RANDOM', _secret);
    if (kind != null) {
      _send(MessageType.certificateVerify, proofOf(kind, said.messages));
    }
    final (own, peer) = protections12(
      suite,
      _secret,
      hello.random,
      _answer.random,
    );
    _reading = peer;
    channel
      ..sendChange()
      ..changeWriting(own);
    _send(MessageType.finished, _finished('client finished'));
    _step = .change;
  }

  void _send(int type, List<int> content) {
    final bytes = message(type, content);
    said.add(bytes);
    channel.sendMessage(bytes);
  }

  /// What a side says at the end of the handshake.
  Uint8List _finished(String label) =>
      expand12(suite.hash, _secret, label, said.digest, 12);

  @override
  void takeChange(Uint8List content) {
    if (_step != .change || content.length != 1 || content[0] != 1) {
      throw unexpected;
    }
    channel.changeReading(_reading!);
    _step = .finished;
  }

  /// Checks that the server saw the same messages.
  void _checkFinished(Uint8List message, String label) {
    final code = Uint8List.sublistView(message, messageHeader);
    if (!isSameCode(_finished(label), code)) throw changedHandshake;
    _secret.fillRange(0, _secret.length, 0);
  }

  @override
  void prepareText() {
    if (suite.cipher == .chaCha20 || channel.written < _recordsPerKey) return;
    // Nobody can take another key in this version.
    throw const TlsFailure(
      .internalError,
      'The connection has sent as much as its key is good for.',
    );
  }

  @override
  void clear() {
    if (_step.index > _Step.verdict.index) {
      _secret.fillRange(0, _secret.length, 0);
    }
    if (_step.index > _Step.keyExchange.index) _share.clear();
    _reading?.clear();
  }

  static const _wrong = TlsFailure(
    .illegalParameter,
    'The server said something that makes no sense.',
  );
}

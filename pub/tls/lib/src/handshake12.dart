/// The handshake of TLS 1.2 after both first messages.
/// [RFC 5246](https://www.rfc-editor.org/rfc/rfc5246#section-7.4),
/// [RFC 8422](https://www.rfc-editor.org/rfc/rfc8422)
library;

import 'dart:typed_data';

import 'channel.dart';
import 'cipher_suite.dart';
import 'failure.dart';
import 'handshake.dart';
import 'hello.dart';
import 'hmac.dart';
import 'key_exchange.dart';
import 'key_schedule.dart';
import 'message.dart';
import 'public_key.dart';
import 'record.dart';
import 'signature.dart';

/// What a side waits for.
enum _Step() {
  certificate,
  keyExchange,
  done,
  proof,
  change,
  finished,
  verdict,
  nothing,
}

/// What a side does after the server chose TLS 1.2.
sealed class Handshake12(
  super.channel,
  super.said,
  super.suite, {
  required super.random,
  required super.log,
  required super.identity,
  super.protocol,

  /// How many records to protect with the key of AES-GCM.
  required final int _recordsPerKey,
}) extends Handshake {
  late _Step _step = _start;

  /// What all keys come from.
  Uint8List? _secret;
  Protection? _reading, _writing;

  bool get _isClient;

  /// What this side waits for first.
  _Step get _start;

  @override
  TlsState get state => switch (_step) {
    .verdict => .judging,
    .nothing => .open,
    _ => .shaking,
  };

  /// Makes the keys of both sides from the [shared] secret, which this
  /// overwrites, and from what they said at random. All that they said so far
  /// is in it too if this [isBound], so that no other connection has the same.
  /// https://www.rfc-editor.org/rfc/rfc7627
  void _makeKeys(
    Uint8List shared,
    Uint8List client,
    Uint8List server, {
    required bool isBound,
  }) {
    final secret = _secret = expand12(
      suite.hash,
      shared,
      isBound ? 'extended master secret' : 'master secret',
      isBound ? said.digest : Uint8List.fromList([...client, ...server]),
      48,
    );
    shared.fillRange(0, shared.length, 0);
    log('CLIENT_RANDOM', secret);
    final (first, second) = protections12(suite, secret, client, server);
    _writing = _isClient ? first : second;
    _reading = _isClient ? second : first;
  }

  /// What a side says at the end of the handshake.
  Uint8List _finished({required bool byClient}) => expand12(
    suite.hash,
    _secret!,
    byClient ? 'client finished' : 'server finished',
    said.digest,
    12,
  );

  /// Says that all that follows is protected, and that this is all.
  void _sayFinished() {
    channel
      ..sendChange()
      ..changeWriting(_writing!);
    say(MessageType.finished, _finished(byClient: _isClient));
  }

  @override
  void takeChange(Uint8List content) {
    if (_step != .change || content.length != 1 || content[0] != 1) {
      throw unexpected;
    }
    channel.changeReading(_reading!);
    _step = .finished;
  }

  /// Checks that the other side saw the same messages.
  void _checkFinished(Uint8List message) {
    final code = Uint8List.sublistView(message, messageHeader);
    if (!isSameCode(_finished(byClient: !_isClient), code)) {
      throw changedHandshake;
    }
  }

  static List<Uint8List> _certificatesIn(FieldReader fields) {
    final list = fields.part(3), found = <Uint8List>[];
    fields.close();
    while (!list.isEmpty) {
      found.add(list.list(3));
    }
    return found;
  }

  /// Tells who this side is, if it [tells].
  void _introduce({required bool tells}) => say(
    MessageType.certificate,
    sized(3, [
      if (tells)
        for (final bytes in identity!.certificates) ...sized(3, bytes),
    ]),
  );

  @override
  void prepareText() {
    if (suite.cipher == .chaCha20 || channel.written < _recordsPerKey) return;
    // Nobody can take another key in this version.
    throw const TlsFailure(
      .internalError,
      'The connection has sent as much as its key is good for.',
    );
  }

  /// Overwrites the secret, which only the handshake needs.
  void _forget() => _secret?.fillRange(0, _secret!.length, 0);

  @override
  void clear() {
    _forget();
    _reading?.clear();
    _writing?.clear();
  }

  /// The kinds of keys that sign, by their numbers for certificates.
  static const _rsa = 1, _curve = 64;

  /// How a group is told: by its name.
  static const _named = 3;
}

final class ClientHandshake12(
  super.channel,
  super.said,
  @override final ClientHello hello,
  super.suite,
  final ServerHello _answer, {

  /// The key that the client offered to servers of TLS 1.3.
  required final KeyShare _offered,
  required super.random,
  required super.log,
  required super.identity,
  required super.recordsPerKey,
}) extends Handshake12 with OfClient {
  /// The key of this side, and what the server gave for it.
  KeyShare? _share;
  late final Uint8List _public;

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
    checkPointFormats(extensions[Extension.pointFormats]);
    if (extensions[Extension.mainSecret]?.isNotEmpty ?? false) {
      throw malformedMessage;
    }
    channel.expectChange();
  }

  @override
  bool get _isClient => true;

  @override
  _Step get _start => .certificate;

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
        keepCertificates(Handshake12._certificatesIn(fields));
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
        _takesKey = kinds.contains(
          identity?.key.curve == null ? Handshake12._rsa : Handshake12._curve,
        );
      case (.done, MessageType.serverHelloDone):
        fields.close();
        _step = .verdict;
      case (.finished, MessageType.finished):
        _checkFinished(message);
        _forget();
        _step = .nothing;
      default:
        throw unexpected;
    }
    said.add(message);
  }

  /// Takes the key of the server, which the key of its certificate signed.
  void _exchange(Uint8List message, FieldReader fields) {
    final kind = fields.number(1), code = fields.number(2);
    _public = Uint8List.fromList(fields.list(1));
    final group = Group.of(code);
    if (kind != Handshake12._named || !Group.old.contains(group)) {
      throw Handshake.wrong;
    }
    final key = signerKey;
    if (Signer.of(key.curve) != suite.signer) {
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
      _share = KeyShare(group!, random);
    }
  }

  @override
  void accept() {
    final kind = _takesKey ? kindOfProof(isOld: true) : null;
    if (wanted != null) _introduce(tells: kind != null);
    final share = _share!, secret = share.secret(_public);
    if (secret == null) throw Handshake.wrong;
    say(MessageType.clientKeyExchange, sized(1, share.public));
    share.clear();
    _makeKeys(
      secret,
      hello.random,
      _answer.random,
      isBound: _answer.extensions.containsKey(Extension.mainSecret),
    );
    if (kind != null) {
      say(MessageType.certificateVerify, proofOf(kind, said.messages));
    }
    _sayFinished();
    _step = .change;
  }

  @override
  void clear() {
    super.clear();
    _share?.clear();
  }
}

final class ServerHandshake12(
  super.channel,
  super.said,
  super.suite,

  /// What both sides said at random.
  final Uint8List _client,
  final Uint8List _server, {
  required super.random,
  required super.log,
  required super.identity,
  required super.recordsPerKey,

  /// Where the keys come from, and how this side signs.
  required Group group,
  required (int, SignatureAlgorithm) kind,

  /// Whether the client has what binds the keys to all that both sides say.
  required final bool _isBound,
  @override required final ClientWish? wish,
  super.protocol,
}) extends Handshake12 with OfServer {
  final KeyShare _share = KeyShare(group, random);

  this {
    channel.expectChange();
    _introduce(tells: true);
    final part = [
      Handshake12._named,
      ...field(2, group.code),
      ...sized(1, _share.public),
    ];
    final content = Uint8List.fromList([..._client, ..._server, ...part]);
    say(MessageType.serverKeyExchange, [...part, ...proofOf(kind, content)]);
    if (wish case final wish?) {
      say(MessageType.certificateRequest, [
        ...sized(1, [Handshake12._curve, Handshake12._rsa]),
        ...sized(2, [for (final kind in signatureKinds) ...field(2, kind)]),
        ...sized(2, [for (final name in wish.authorities) ...sized(2, name)]),
      ]);
    }
    say(MessageType.serverHelloDone, const []);
  }

  @override
  bool get _isClient => false;

  @override
  _Step get _start => wish == null ? .keyExchange : .certificate;

  @override
  void take(Uint8List message) {
    final fields = FieldReader.of(message);
    switch ((_step, message[0])) {
      case (.nothing, MessageType.clientHello):
        // It wants another handshake.
        channel
          ..countIdle()
          ..sendAlert(.noRenegotiation);
        return;
      case (.certificate, MessageType.certificate):
        final found = Handshake12._certificatesIn(fields);
        takeCertificates(found, .handshakeFailure);
        _step = .keyExchange;
      case (.keyExchange, MessageType.clientKeyExchange):
        final public = fields.list(1);
        fields.close();
        final secret = _share.secret(public);
        if (secret == null) throw Handshake.wrong;
        _share.clear();
        said.add(message);
        _makeKeys(secret, _client, _server, isBound: _isBound);
        _step = certificates.isEmpty ? .change : .proof;
        return;
      case (.proof, MessageType.certificateVerify):
        checkSignature(fields, signerKey, said.messages, isOld: true);
        _step = .change;
      case (.finished, MessageType.finished):
        _checkFinished(message);
        said.add(message);
        _step = .verdict;
        // Nobody has to judge a client that does not tell who it is.
        if (certificates.isEmpty) accept();
        return;
      default:
        throw unexpected;
    }
    said.add(message);
  }

  @override
  void accept() {
    _sayFinished();
    _forget();
    _step = .nothing;
  }

  @override
  void clear() {
    super.clear();
    _share.clear();
  }
}

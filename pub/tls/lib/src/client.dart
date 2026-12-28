part of 'connection.dart';

/// The side of a connection that asks.
final class TlsClient._(
  /// The name or the address that the certificate of the server must have.
  final String host,
  final ClientHello _hello,
  super._channel,
  super._random,
  super._keyLog,
  super._recordsPerKey,
  super._identity,
) extends TlsConnection {
  late final _said = Transcript(keepsAll: _identity != null);

  /// The keys that this side offers, the best first.
  late var _shares = () {
    final best = KeyShare(Group.known.first, _random);
    if (isCompact) return [best];
    // Few servers know that one yet, and to ask again takes time.
    return [best, best.plain];
  }();

  /// What the server said when it asked for another first message.
  ServerHello? _wish;

  @override
  Uint8List get _clientRandom => _hello.random;

  @override
  bool get _allowsTls12 => _hello.allowsTls12;

  /// Starts a connection to [host], over which the client may speak one of
  /// [protocols], the best first.
  ///
  /// A server that asks gets to know [identity], once somebody has accepted that
  /// server. It gets no certificate if there is none, or if it knows no
  /// signature that fits the key, and may end the connection then.
  ///
  /// [keyLog] gets lines by which others can read the whole connection, in the
  /// format of [RFC 9850](https://www.rfc-editor.org/rfc/rfc9850). It is for
  /// finding errors. Unless it [allowsTls12], the server has to speak TLS 1.3.
  ///
  /// After [recordsPerKey] records this side takes a new key. TLS 1.2 has none,
  /// so that the connection ends there, unless its cipher is ChaCha20. The
  /// default is what [AES-GCM][limit] is good for.
  ///
  /// [limit]: https://www.rfc-editor.org/rfc/rfc9846#section-5.5
  factory({
    required String host,
    List<String> protocols = const [],
    TlsIdentity? identity,
    Random? random,
    void Function(String line)? keyLog,
    bool allowsTls12 = true,
    int? recordsPerKey,
  }) {
    final source = random ?? Random.secure();
    final hello = ClientHello(
      source,
      domain: domainOf(host),
      protocols: _namesOf(protocols),
      allowsTls12: allowsTls12,
    );
    return TlsClient._(
      host,
      hello,
      Channel(isClient: true),
      source,
      keyLog,
      recordsPerKey,
      identity,
    ).._greet();
  }

  void _greet({Uint8List? cookie}) {
    final message = _hello.encode(_shares, cookie: cookie);
    _said.add(message);
    _channel.sendMessage(message);
  }

  @override
  void _clear() {
    _forget();
    super._clear();
  }

  void _forget() {
    for (final share in _shares) {
      share.clear();
    }
  }

  @override
  void _begin(Uint8List message) {
    if (message[0] == MessageType.helloRequest && _hello.allowsTls12) {
      // This is the handshake that it wants.
      FieldReader.of(message).close();
      return _channel.countIdle();
    }
    if (message[0] != MessageType.serverHello) throw unexpected;
    final answer = ServerHello.of(message, _hello);
    _said
      ..choose(answer.suite.hash, asksAgain: answer.asksAgain)
      ..add(message);
    if (answer.asksAgain) {
      _askAgain(answer);
    } else if (answer.isOld) {
      _startOld(answer);
    } else {
      _start(answer);
    }
  }

  /// Sends another first message, as [wish] of the server says.
  void _askAgain(ServerHello wish) {
    if (_wish != null) throw unexpected;
    _wish = wish;
    _channel
      ..checkBoundary()
      ..owesChange = true;
    final cookie = wish.cookie;
    if (wish.share case (final code, _)?) {
      final group = Group.of(code);
      if (group == null || _shares.any((share) => share.group == group)) {
        throw _wrongShare;
      }
      _forget();
      _shares = [KeyShare(group, _random)];
    } else if (cookie == null) {
      throw const TlsFailure(
        .illegalParameter,
        'The server asks for the same once more.',
      );
    }
    _greet(cookie: cookie);
  }

  void _startOld(ServerHello answer) {
    if (_wish != null) {
      throw const TlsFailure(
        .illegalParameter,
        'The server changed its mind about the version.',
      );
    }
    _handshake = ClientHandshake12(
      _channel,
      _said,
      _hello,
      answer.suite,
      answer,
      offered: _shares.last,
      random: _random,
      log: _log,
      identity: _identity,
      recordsPerKey: _recordsPerKey ?? _mostOldRecords,
    );
  }

  void _start(ServerHello answer) {
    final wish = _wish, share = answer.share;
    if (share == null) {
      throw const TlsFailure(
        .missingExtension,
        'The server has no part in the exchange of keys.',
      );
    }
    if (wish != null && wish.suite != answer.suite) {
      throw const TlsFailure(
        .illegalParameter,
        'The server changed its mind about the cipher.',
      );
    }
    final (code, public) = share;
    final secret = _shares
        .where((share) => share.group.code == code)
        .firstOrNull
        ?.secret(public);
    if (secret == null) throw _wrongShare;
    _forget();
    if (wish == null) _channel.owesChange = true;
    _handshake = ClientHandshake13(
      _channel,
      _said,
      _hello,
      answer.suite,
      secret,
      log: _log,
      identity: _identity,
      random: _random,
      recordsPerKey: _recordsPerKey ?? 1 << 23,
    );
  }

  static const _wrongShare = TlsFailure(
    .illegalParameter,
    'The server has a wrong part in the exchange of keys.',
  );

  @override
  TlsFailure? _judge(Handshake handshake, TlsRoots roots, int now) =>
      judgeServer(
        handshake.leaf,
        handshake.others,
        roots.certificates,
        host: host,
        now: now,
      );
}

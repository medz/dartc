part of 'connection.dart';

/// The side of a connection that answers.
///
/// Its state is [TlsState.judging] only for a client that shows a certificate.
final class TlsServer._(
  /// What the server may speak, the best first.
  final List<Uint8List> _protocols,
  final bool _needsProtocol,
  final ClientWish? _wish,
  @override final bool _allowsTls12,
  super._channel,
  super._random,
  super._keyLog,
  super._recordsPerKey,
  super._identity,
) extends TlsConnection {
  late final _said = Transcript(keepsAll: _wish != null && _allowsTls12);

  /// The first message of the client, and what the server asked for in answer
  /// to one.
  late ClientOffer _offer;
  (CipherSuite, Group)? _asked;

  @override
  Uint8List get _clientRandom => _offer.random;

  /// Waits for a client, to which this side is [identity].
  ///
  /// The server chooses the first of [protocols] that the client may speak too.
  /// If there is none, the connection ends, unless one of them does not say
  /// what it may speak, or the server does not [needsProtocol].
  ///
  /// The server asks who the client is if it [asksClient] or [needsClient], and
  /// ends a connection with one that does not tell if it [needsClient]. It
  /// names [authorities] as those who may vouch for the client.
  ///
  /// The rest is as for a [TlsClient].
  factory({
    required TlsIdentity identity,
    List<String> protocols = const [],
    bool needsProtocol = true,
    bool asksClient = false,
    bool needsClient = false,
    TlsRoots? authorities,
    Random? random,
    void Function(String line)? keyLog,
    bool allowsTls12 = true,
    int? recordsPerKey,
  }) => TlsServer._(
    _namesOf(protocols),
    needsProtocol,
    asksClient || needsClient
        ? ClientWish(
            isRequired: needsClient,
            authorities: [
              if (authorities != null)
                for (final root in authorities.certificates) root.subject,
            ],
          )
        : null,
    allowsTls12,
    Channel(isClient: false),
    random ?? Random.secure(),
    keyLog,
    recordsPerKey,
    identity,
  );

  @override
  void _begin(Uint8List message) {
    if (message[0] != MessageType.clientHello) throw unexpected;
    final offer = _offer = .of(message, allowsTls12: _allowsTls12);
    final key = _identity!.key;
    final suite = offer.suitesFor(.of(key.curve)).firstOrNull;
    final kind = kindFor(key, offer.signatures, isOld: offer.isOld);
    final group = offer.groups.firstOrNull;
    if (suite == null ||
        kind == null ||
        group == null ||
        !offer.knowsCurveOf(key)) {
      throw const TlsFailure(
        .handshakeFailure,
        'The client knows no cipher, signature or group that the server does.',
      );
    }
    _said.add(message);
    if (offer.isOld) {
      if (_asked != null) throw Handshake.wrong;
      _startOld(suite, kind, group);
    } else {
      _start(suite, kind, group);
    }
  }

  /// The protocol of both sides, or null if one does not say what it may speak.
  Uint8List? _chooseProtocol() {
    final theirs = _offer.protocols;
    if (_protocols.isEmpty || theirs.isEmpty) return null;
    for (final name in _protocols) {
      if (theirs.any((other) => isSame(name, other))) return name;
    }
    if (!_needsProtocol) return null;
    throw const TlsFailure(
      .noApplicationProtocol,
      'The client speaks no protocol that the server does.',
    );
  }

  void _start(CipherSuite suite, (int, SignatureAlgorithm) kind, Group best) {
    final offer = _offer, asked = _asked;
    _channel.dropsChanges = true;
    // Another first message costs more time than a better group is worth.
    final group = offer.groups
        .where((group) => offer.shares.containsKey(group.code))
        .firstOrNull;
    if (asked == null && group == null) return _askFor(suite, best);
    if (asked != null && asked != (suite, group)) {
      throw const TlsFailure(
        .illegalParameter,
        'The client does not do what the server asked for.',
      );
    }
    final protocol = _chooseProtocol();
    final share = KeyShare(group!, _random);
    final secret = share.secret(offer.shares[group.code]!);
    share.clear();
    if (secret == null) throw Handshake.wrong;
    _said.choose(suite.hash, asksAgain: false);
    _answer(offer.accept(suite, randomBytes(_random, 32), share));
    if (asked == null) {
      _channel.sendChange();
      if (offer.hasEarlyText) _channel.skipEarlyText();
    }
    _handshake = ServerHandshake13(
      _channel,
      _said,
      suite,
      secret,
      log: _log,
      identity: _identity,
      random: _random,
      recordsPerKey: _recordsPerKey ?? 1 << 23,
      kind: kind,
      wish: _wish,
      protocol: protocol,
    );
  }

  /// Asks for another first message, with a key of [group].
  void _askFor(CipherSuite suite, Group group) {
    _asked = (suite, group);
    _said.choose(suite.hash, asksAgain: true);
    _channel.checkBoundary();
    _answer(_offer.askFor(suite, group));
    _channel.sendChange();
    if (_offer.hasEarlyText) _channel.skipEarlyText();
  }

  void _startOld(
    CipherSuite suite,
    (int, SignatureAlgorithm) kind,
    Group group,
  ) {
    final offer = _offer, protocol = _chooseProtocol();
    // A client of TLS 1.3 then sees that somebody made it choose TLS 1.2.
    final random = randomBytes(_random, 32)..setAll(24, downgrade12);
    _said.choose(suite.hash, asksAgain: false);
    _channel.checkBoundary();
    _answer(offer.acceptOld(suite, random, protocol));
    _handshake = ServerHandshake12(
      _channel,
      _said,
      suite,
      offer.random,
      random,
      log: _log,
      identity: _identity,
      random: _random,
      recordsPerKey: _recordsPerKey ?? _mostOldRecords,
      group: group,
      kind: kind,
      isBound: offer.isBound,
      wish: _wish,
      protocol: protocol,
    );
  }

  void _answer(Uint8List message) {
    _said.add(message);
    _channel.sendMessage(message);
  }

  @override
  TlsFailure? _judge(Handshake handshake, TlsRoots roots, DateTime now) =>
      judgeClient(
        handshake.leaf,
        handshake.others,
        roots.certificates,
        now: now,
      );
}

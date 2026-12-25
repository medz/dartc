part of 'tls.dart';

/// What Schannel uses for all connections of an identity.
final class _SchannelIdentity(final TlsIdentity _identity) {
  this {
    _finalizer.attach(this, _releases);
  }

  static final _finalizer = Finalizer<List<void Function()>>((releases) {
    for (final release in releases) {
      release();
    }
  });
  final _releases = <void Function()>[];

  static const _x509 = 1;

  /// A store in memory with [certificates]. [take] gets the first of them.
  static int _storeOf(
    List<Uint8List> certificates, [
    void Function(int certificate)? take,
  ]) {
    const inMemory = 2;
    const always = 4;
    final store = _openStore(inMemory, 0, 0, 0, 0);
    for (final (i, der) in certificates.indexed) {
      final certificate = _written(
        (place) =>
            _addToStore(store, _x509, startOf(der), der.length, always, place),
      );
      if (certificate == 0) throw _Der._wrong;
      if (i == 0 && take != null) {
        take(certificate);
      } else {
        _freeCertificate(certificate);
      }
    }
    return store;
  }

  /// Schannel sends the authorities between a certificate and its root only if
  /// the system finds them. So they go where it keeps those of the user, which
  /// makes nobody trust them. They stay, since other programs may use them too.
  static void _offer(Iterable<Uint8List> chain) {
    final between = [
      for (final der in chain)
        if (Certificate(der) case final own when own.subject != own.issuer) der,
    ];
    if (between.isEmpty) return;
    const ofSystem = 10;
    const ofUser = 0x10000;
    const unlessThere = 2;
    final name = wideText('CA');
    final store = _openStore(ofSystem, 0, 0, ofUser, addressOf(name));
    for (final der in between) {
      final added = _addToStore(
        store,
        _x509,
        startOf(der),
        der.length,
        unlessThere,
        0,
      );
      if (added == 0) throw const TlsFailure('Cannot offer the certificates');
    }
    _closeStore(store, 0);
  }

  late final int forClients = _acquire(isServer: false);
  late final int forClientsWithoutOwn = _acquire(
    isServer: false,
    withOwn: false,
  );
  late final int forServers = _acquire(isServer: true);

  int _acquire({required bool isServer, bool withOwn = true}) {
    final lent = _Lent();
    var own = 0, key = 0, authorities = 0;
    try {
      if (withOwn && _identity.key != null && _identity.chain.isNotEmpty) {
        _closeStore(_storeOf(_identity.chain, (first) => own = first), 0);
        _offer(_identity.chain.skip(1));
        key = _keepKey(_identity, own, lent);
      }
      if (isServer && _identity.authorities.isNotEmpty) {
        authorities = _storeOf(_identity.authorities);
      }
      return _request(isServer, own, authorities, lent);
    } finally {
      if (key != 0) _deleteKey(key, 0);
      if (own != 0) _freeCertificate(own);
      if (authorities != 0) _closeStore(authorities, 0);
      lent.free();
    }
  }

  int _request(bool isServer, int own, int authorities, _Lent lent) {
    // The versions, one bit for each side.
    const tls12 = 0xc00;
    const tls13 = 0x3000;
    final wanted = _identity.needsTls13 ? tls13 : tls12 | tls13;
    final parameters = Bytes(40)..set32(16, ~wanted);

    const version = 5;
    const checksItself = 8;
    const onlyGivenOnes = 0x10;
    const withoutAccounts = 2;
    final data = Bytes(72)
      ..set32(0, version)
      ..set32(8, own == 0 ? 0 : 1)
      ..set64(16, lent.bytes(Bytes(8)..set64(0, own)))
      ..set64(24, authorities)
      ..set32(52, isServer ? withoutAccounts : checksItself | onlyGivenOnes)
      ..set32(56, 1)
      ..set64(64, lent.bytes(parameters));

    const forServer = 1;
    const forClient = 2;
    final given = lent.bytes(data);
    final package = wideText('Microsoft Unified Security Protocol Provider');
    final credential = allocateMemory(16);
    final expiry = Bytes(8);
    final status = _acquireCredential(
      0,
      addressOf(package),
      isServer ? forServer : forClient,
      0,
      given,
      0,
      0,
      credential,
      addressOf(expiry),
    );
    if (status != 0) {
      freeMemory(credential);
      throw _schannelFailure(status, 'Cannot use the certificate');
    }
    _releases.add(() {
      _freeCredential(credential);
      freeMemory(credential);
    });
    return credential;
  }

  /// What looks for chains to roots: that of the system, and one that knows no
  /// roots but those of the program.
  late final List<int> _engines = [
    if (_identity.withSystemRoots) 0,
    if (_identity.trusted.isNotEmpty) _engineFor(_identity.trusted),
  ];

  int _engineFor(List<Uint8List> roots) {
    const anyIsEnough = 1;
    final store = _storeOf(roots);
    final configuration = Bytes(88)
      ..set32(0, 88)
      ..set64(64, store)
      ..set32(80, anyIsEnough);
    final engine = _written(
      (place) => _createEngine(addressOf(configuration), place),
    );
    _closeStore(store, 0);
    // Zero would stand for what trusts the roots of the system.
    if (engine == 0) throw const TlsFailure('Cannot trust the certificates');
    _releases.add(() => _freeEngine(engine));
    return engine;
  }

  /// Why nobody trusts [certificate] as that of [host], or of a client, or 0.
  int judge(int certificate, String? host) {
    const unknownRoot = 0x800b0109;
    var reason = unknownRoot;
    for (final engine in _engines) {
      reason = _judge(engine, certificate, host);
      if (reason == 0) break;
    }
    return reason;
  }

  static int _judge(int engine, int certificate, String? host) {
    // The other side has to send all but the root.
    const downloadsNone = 0x2000;
    const storeOfCertificate = 32;
    final use = Bytes(32)..set32(0, 32);
    final chain = _written(
      (place) => _buildChain(
        engine,
        certificate,
        0,
        loadInt64(certificate + storeOfCertificate),
        addressOf(use),
        downloadsNone,
        0,
        place,
      ),
    );
    if (chain == 0) throw const TlsFailure('Cannot look for a trusted root');
    const forTls = 4;
    const ofClient = 1;
    const ofServer = 2;
    final lent = _Lent();
    final details = Bytes(24)
      ..set32(0, 24)
      ..set32(4, host == null ? ofClient : ofServer)
      ..set64(16, host == null ? 0 : lent.text(host));
    final parameters = lent.bytes(
      Bytes(16)
        ..set32(0, 16)
        ..set64(8, lent.bytes(details)),
    );
    final status = Bytes(24)..set32(0, 24);
    _checkChain(forTls, chain, parameters, addressOf(status));
    _freeChain(chain);
    lent.free();
    return status.getUint32(4);
  }
}

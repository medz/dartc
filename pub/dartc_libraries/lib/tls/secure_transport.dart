part of 'tls.dart';

/// Secure Transport, which knows TLS up to 1.2 and tells nobody the keys. It has
/// no function with which a server answers the protocols of a client, so there a
/// server is one without support for ALPN.
final class _SecureTransport() extends _SecurityLibrary {
  @override
  TlsAbilities? abilities({required bool isServer}) =>
      const TlsAbilities('Secure Transport', newest: .tls12);

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _TransportSession(identity, native as _SecurityIdentity, request);
}

final class _TransportSession(super._identity, super._objects, super._request)
    extends _SecuritySession {
  this {
    const serverSide = 0;
    const clientSide = 1;
    const stream = 0;
    const tls12 = 8;
    _context = _sslCreate(
      0,
      _request.isServer ? serverSide : clientSide,
      stream,
    );
    _sslSetFunctions(_context, _reader, _writer);
    _sslSetLeastVersion(_context, tls12);
    if (_objects.own != 0) {
      _checkSecurity(
        _sslSetCertificate(_context, _objects.own),
        'Cannot use the certificate',
      );
    }
    _request.isServer ? _prepareServer() : _prepareClient();
    if (_identity.allowsRenegotiation) {
      _sslSetOption(_context, _allowRenegotiation, 1);
    }
  }

  static const _breakOnServer = 0;
  static const _breakOnClient = 2;
  static const _allowRenegotiation = 8;

  static const _wouldBlock = -9803;
  static const _aborted = -9806;
  static const _closedWithoutEnd = -9816;
  static const _authenticated = -9841;

  late final int _context;

  void _prepareServer() {
    const requires = 1;
    const requests = 2;
    if (!_request.requestsCertificate && !_request.requiresCertificate) return;
    _sslSetOption(_context, _breakOnClient, 1);
    _sslSetClientSide(
      _context,
      _request.requiresCertificate ? requires : requests,
    );
    if (_objects.authorities != 0) {
      _sslSetAuthorities(_context, _objects.authorities, 1);
    }
  }

  void _prepareClient() {
    _sslSetOption(_context, _breakOnServer, 1);
    final host = _request.host!;
    // Only names tell a server whom the client wants.
    if (parseAddress(host) == null) {
      final name = toCString(host);
      _sslSetHost(_context, addressOf(name), name.length - 1);
    }
    if (_request.protocols.isNotEmpty) _setProtocols(_request.protocols);
  }

  void _setProtocols(List<String> protocols) {
    final names = cf.makeArray(protocols.map(cf.makeString).toList());
    _sslSetProtocols(_context, names);
    cf.release(names);
  }

  List<String> get _protocols {
    final names = _written((place) => _sslProtocols(_context, place));
    if (names == 0) return const [];
    final result = cf.readArray(names).map(cf.readString).toList();
    cf.release(names);
    return result;
  }

  final _transport = _MemoryTransport();

  /// How many bytes of the current record the library did not take yet.
  var _left = 0;

  @override
  void receive(Uint8List data) => _transport.receive(data);

  /// The type, the version and the length of a record.
  static const _header = 5;
  static const _alert = 21;

  /// Whether the other side speaks another protocol.
  var _isOther = false;

  /// Whether the other side said that it ends. An alert says that, or why it
  /// must. The library would then write nothing more itself, though the other
  /// side may still read, so it never sees the alert.
  bool get _isEndNext =>
      _left == 0 && _transport.available > 0 && _transport[0] == _alert;

  @override
  void receiveEnd() => _transport.isOver = true;

  @override
  Uint8List? takeOutput() => _transport.takeOutput();

  /// The session that the library works for. It calls the functions below only
  /// while one of its own runs.
  static _TransportSession? _current;

  static final int _reader =
      Pointer.fromFunction<Int32 Function(IntPtr, IntPtr, IntPtr)>(
        _give,
        _closedWithoutEnd,
      ).address;
  static final int _writer =
      Pointer.fromFunction<Int32 Function(IntPtr, IntPtr, IntPtr)>(
        _take,
        _closedWithoutEnd,
      ).address;

  static int _give(int connection, int address, int size) =>
      _current!._fill(address, size);

  static int _take(int connection, int address, int size) {
    _current!._transport.take(address, loadInt64(size));
    return 0;
  }

  /// Gives the library as many bytes as it wants, or all.
  int _fill(int address, int size) {
    final wanted = loadInt64(size);
    var done = 0;
    while (done < wanted && (_left > 0 || _beginRecord())) {
      final most = _left < wanted - done ? _left : wanted - done;
      final count = _transport.give(address + done, most);
      if (count == 0) break;
      done += count;
      _left -= count;
    }
    store64(size, done);
    return done == wanted
        ? 0
        : _transport.isOver
        ? _closedWithoutEnd
        : _wouldBlock;
  }

  /// Whether the library may have the next record, the head of which is there.
  bool _beginRecord() {
    if (_transport.available < _header || _isConnected && _isEndNext) {
      return false;
    }
    final type = _transport[0];
    // The library would wait for more of whatever this is.
    if (type < 20 || type > 24) {
      _isOther = true;
      return false;
    }
    _left = _header + (_transport[3] << 8 | _transport[4]);
    return true;
  }

  int _run(int Function() operation) {
    _current = this;
    try {
      final result = operation();
      if (_isOther) throw const TlsFailure('The other side does not speak TLS');
      return result;
    } finally {
      _current = null;
    }
  }

  @override
  bool shakeHands() {
    // Another call would begin anew.
    while (!_isConnected) {
      final status = _run(() => _sslShakeHands(_context));
      switch (status) {
        case 0:
          _isConnected = true;
        case _wouldBlock:
          return false;
        case _authenticated:
          final trust = _written((place) => _sslTrust(_context, place));
          // Else the client has no certificate, which was only requested.
          if (trust != 0) _judge(trust);
        case _:
          throw _securityFailure(status, 'Handshake error');
      }
    }
    return true;
  }

  @override
  String? get protocol => _request.isServer ? null : _protocols.singleOrNull;

  var _isConnected = false;
  var _isOver = false;

  @override
  Uint8List? read(int most) {
    if (_isOver) return null;
    final read = Bytes(8);
    var status = 0;
    final result = _decrypted(most, (address, size) {
      status = _run(() => _sslRead(_context, address, size, addressOf(read)));
      return read.getInt64(0);
    });
    if (result != null) return result;
    switch (status) {
      case 0 || _wouldBlock:
        if (!_isEndNext) return Uint8List(0);
        _isOver = true;
        return null;
      case _closedWithoutEnd || _aborted when _transport.isOver:
        _isOver = true;
        return null;
      case _:
        throw _securityFailure(status, 'Cannot read secure data');
    }
  }

  @override
  void write(Uint8List data) {
    final status = _run(
      () => _transport.write(
        data,
        (address, size) => _sslWrite(_context, address, size, _result),
      ),
    );
    _checkSecurity(status, 'Cannot write secure data');
  }

  /// The library reads nothing more once it told the end. If the other side may
  /// still send, only the connection below tells it.
  @override
  void end() {
    if (_isOver) _run(() => _sslClose(_context));
  }

  @override
  void close() => cf.release(_context);
}

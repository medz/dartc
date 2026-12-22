part of 'tls.dart';

/// Secure Transport, which knows TLS up to 1.2. It has no function for a server
/// that chooses a protocol, and tells nobody the keys.
final class _SecureTransport() extends _SecurityLibrary {
  @override
  TlsAbilities? abilities({required bool isServer}) => TlsAbilities(
    'Secure Transport',
    newest: .tls12,
    choosesProtocol: !isServer,
  );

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

  // The records that came, of which the library did not read all of the first,
  // and the start of the next one.
  final _input = <Uint8List>[];
  var _at = 0;
  final _record = BytesBuilder();
  var _isInputOver = false;

  final _output = BytesBuilder();

  @override
  void receive(Uint8List data) {
    _record.add(data);
    var left = _record.takeBytes();
    while (left.length >= _header) {
      // The library would wait for more of whatever this is.
      if (left[0] < 20 || left[0] > 24) {
        _isOther = true;
        return;
      }
      final size = _header + (left[3] << 8 | left[4]);
      if (left.length < size) break;
      _input.add(Uint8List.sublistView(left, 0, size));
      left = Uint8List.sublistView(left, size);
    }
    _record.add(left);
  }

  /// The type, the version and the length of a record.
  static const _header = 5;
  static const _alert = 21;

  /// Whether the other side speaks another protocol.
  var _isOther = false;

  /// Whether the other side said that it ends. An alert says that, or why it
  /// must. The library would then write nothing more itself, though the other
  /// side may still read, so it never sees the alert.
  bool get _isEndNext =>
      _at == 0 && _input.isNotEmpty && _input[0][0] == _alert;

  @override
  void receiveEnd() => _isInputOver = true;

  @override
  Uint8List? takeOutput() => _output.isEmpty ? null : _output.takeBytes();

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
    _current!._output.add(bytesAt(address, loadInt64(size)));
    return 0;
  }

  /// Gives the library as many bytes as it wants, or all.
  int _fill(int address, int size) {
    final wanted = loadInt64(size);
    final target = Bytes.at(address, wanted);
    var done = 0;
    while (done < wanted && _input.isNotEmpty) {
      if (_isConnected && _isEndNext) break;
      final first = _input.first;
      final rest = first.length - _at;
      final count = rest < wanted - done ? rest : wanted - done;
      target.copy(done, bytesOf(first), first.offsetInBytes + _at, count);
      done += count;
      _at += count;
      if (_at < first.length) break;
      _input.removeAt(0);
      _at = 0;
    }
    store64(size, done);
    return done == wanted
        ? 0
        : _isInputOver
        ? _closedWithoutEnd
        : _wouldBlock;
  }

  int _run(int Function() operation) {
    if (_isOther) throw const TlsFailure('The other side does not speak TLS');
    _current = this;
    try {
      return operation();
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
    // The number of bytes comes first.
    final bytes = Bytes(8 + most);
    final status = _run(() {
      final address = addressOf(bytes);
      return _sslRead(_context, address + 8, most, address);
    });
    final length = bytes.getInt64(0);
    if (length > 0) {
      return listOf(Bytes(length)..copy(0, bytes, 8, length), length)
          as Uint8List;
    }
    switch (status) {
      case 0 || _wouldBlock:
        if (!_isEndNext) return Uint8List(0);
        _isOver = true;
        return null;
      case _closedWithoutEnd || _aborted when _isInputOver:
        _isOver = true;
        return null;
      case _:
        throw _securityFailure(status, 'Cannot read secure data');
    }
  }

  @override
  void write(Uint8List data) {
    final done = Bytes(8);
    final status = _run(
      () => withBytes(
        data,
        (address, length) =>
            _sslWrite(_context, address, length, addressOf(done)),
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

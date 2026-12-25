part of 'tls.dart';

// Which files have the functions, of version 3 or any that can stand for it.
late DynamicLibrary _ssl;
late DynamicLibrary _crypto;

/// The library of Linux.
final class OpenSsl._() extends TlsLibrary {
  /// The library in these files, or null if the system has them not. Each name
  /// is that of the interface, which all of version 3 have.
  static OpenSsl? load({
    String ssl = 'libssl.so.3',
    String crypto = 'libcrypto.so.3',
  }) {
    try {
      final first = DynamicLibrary.open(crypto);
      _ssl = DynamicLibrary.open(ssl);
      _crypto = first;
      return OpenSsl._();
    } on ArgumentError {
      return null;
    }
  }

  @override
  TlsAbilities? abilities({required bool isServer}) => _abilities;

  /// The system can be set to leave versions out.
  late final TlsAbilities? _abilities = () {
    final context = _contextNew(_sslMethod());
    final knows = [
      for (final version in const [_tls12, _tls13])
        _contextControl(context, _setLeastVersion, version, 0) == 1 &&
            switch (_contextControl(context, _getMostVersion, 0, 0)) {
              0 => true,
              final most => most >= version,
            },
    ];
    _contextFree(context);
    return switch (knows) {
      [_, true] => const TlsAbilities(
        'OpenSSL',
        newest: .tls13,
        logged: {.tls12, .tls13},
      ),
      [true, _] => const TlsAbilities(
        'OpenSSL',
        newest: .tls12,
        logged: {.tls12},
      ),
      _ => null,
    };
  }();

  static const _setLeastVersion = 123;
  static const _getMostVersion = 131;
  static const _tls12 = 0x303;
  static const _tls13 = 0x304;

  /// What the library says about the last error of a call.
  static TlsFailure _failure(String message) {
    final code = _errorGet();
    if (code == 0) return TlsFailure(message);
    final text = Bytes(256);
    _errorDescribe(code, addressOf(text), text.length);
    _errorClear();
    return TlsFailure(
      message,
      reason: textAt(addressOf(text)),
      code: code & 0x7fffff,
    );
  }

  /// The object that [read] makes of [data], which it gets the address of a
  /// pointer to.
  static int _parse(Uint8List data, int Function(int place, int length) read) {
    final size = data.length;
    // The pointer comes first, in the same block as the data.
    final block = allocateMemory(8 + size);
    Bytes.at(block, 8 + size).copy(8, bytesOf(data), data.offsetInBytes, size);
    store64(block, block + 8);
    final object = read(block, size);
    freeMemory(block);
    return object;
  }

  /// What [write] writes to a place once it has told the size.
  static Uint8List _serialize(int Function(int place) write) {
    final size = write(0);
    if (size <= 0) throw _failure('Cannot read a key or certificate');
    final block = allocateMemory(8 + size);
    store64(block, block + 8);
    write(block);
    final bytes = bytesAt(block + 8, size);
    freeMemory(block);
    return bytes;
  }

  static Uint8List _keyBytes(int key) {
    try {
      return _serialize((place) => _keyWrite(key, place));
    } finally {
      _keyFree(key);
    }
  }

  static Uint8List _certificateBytes(int certificate) {
    try {
      return _serialize((place) => _x509Write(certificate, place));
    } finally {
      _x509Free(certificate);
    }
  }

  static int _makeBuffer() => _bufferNew(_bufferMethod());

  @override
  Uint8List decryptKey(PemPart pem, String password) {
    final buffer = _makeBuffer();
    final text = utf8.encode(pem.text);
    _bufferWrite(buffer, startOf(text), text.length);
    final key = _keyReadPem(buffer, 0, 0, addressOf(toCString(password)));
    _bufferFree(buffer);
    return key == 0 ? throw _failure(_wrongPassword.message) : _keyBytes(key);
  }

  @override
  (List<Uint8List>, Uint8List?) readBundle(Uint8List data, String password) {
    final bundle = _parse(data, (place, size) => _bundleRead(0, place, size));
    if (bundle == 0) throw _failure('Neither PEM nor PKCS #12');
    final secret = toCString(password);
    // The key, its certificate and the others.
    final results = Bytes(24);
    final isRead = _bundleParse(
      bundle,
      addressOf(secret),
      addressOf(results),
      addressOf(results) + 8,
      addressOf(results) + 16,
    );
    _bundleFree(bundle);
    if (isRead == 0) throw _failure(_wrongPassword.message);
    final key = results.getInt64(0);
    final owner = results.getInt64(8);
    final others = results.getInt64(16);
    final certificates = [
      if (owner != 0) _certificateBytes(owner),
      if (others != 0)
        for (var i = 0; i < _stackCount(others); i++)
          _certificateBytes(_stackValue(others, i)),
    ];
    if (others != 0) _stackFree(others);
    return (certificates, key == 0 ? null : _keyBytes(key));
  }

  @override
  _OpenSslContext _prepare(TlsIdentity identity) => _OpenSslContext(identity);

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _OpenSslSession(native as _OpenSslContext, request);
}

/// What the library keeps for all connections of an identity.
final class _OpenSslContext(TlsIdentity identity) {
  this {
    const noRenegotiation = 1 << 30;
    // Others may leave without a word, as most libraries let them.
    const ignoreEnd = 1 << 7;
    _contextControl(
      context,
      OpenSsl._setLeastVersion,
      identity.needsTls13 ? OpenSsl._tls13 : OpenSsl._tls12,
      0,
    );
    _contextSetOptions(
      context,
      ignoreEnd | (identity.allowsRenegotiation ? 0 : noRenegotiation),
    );
    if (identity.withSystemRoots) _contextUseSystemRoots(context);
    final store = _contextStore(context);
    for (final der in identity.trusted) {
      final certificate = _certificate(der);
      _storeAdd(store, certificate);
      _x509Free(certificate);
    }
    if (identity.key case final key? when identity.chain.isNotEmpty) {
      _use(identity.chain, key);
    }
    for (final der in identity.authorities) {
      final certificate = _certificate(der);
      _stackPush(authorities, _nameCopy(_x509Subject(certificate)));
      _x509Free(certificate);
    }
    _contextSetChooser(context, _OpenSslSession._chooser, 0);
    _contextSetKeyLog(context, _OpenSslSession._keyLogger);
    _finalizer.attach(this, context);
  }

  static final _finalizer = Finalizer<int>((context) => _contextFree(context));

  final int context = _contextNew(_sslMethod());

  /// The names of the authorities, of which each connection gets a copy.
  late final int authorities = _stackNew();

  static int _certificate(Uint8List der) {
    final certificate = OpenSsl._parse(
      der,
      (place, size) => _x509Read(0, place, size),
    );
    return certificate == 0
        ? throw OpenSsl._failure(_Der._wrong.message)
        : certificate;
  }

  void _use(List<Uint8List> chain, Uint8List key) {
    const addToChain = 14;
    final own = chain.first;
    final isUsed = _contextUseCertificate(context, own.length, startOf(own));
    if (isUsed != 1) throw OpenSsl._failure('Cannot use the certificate');
    for (final der in chain.skip(1)) {
      // The context keeps it.
      _contextControl(context, addToChain, 0, _certificate(der));
    }
    final reference = OpenSsl._parse(
      key,
      (place, size) => _keyRead(0, place, size),
    );
    if (reference == 0) throw OpenSsl._failure('Wrong private key');
    final fits = _contextUseKey(context, reference);
    _keyFree(reference);
    if (fits != 1) {
      throw OpenSsl._failure('The private key belongs to no certificate');
    }
  }
}

final class _OpenSslSession(
  final _OpenSslContext _context,
  final TlsRequest _request,
) extends TlsSession {
  this {
    // Whenever there is no input, the library shall ask again.
    _bufferSetFlags(_buffer, _asksAgain);
    _sslSetBuffers(_connection, _buffer, _buffer);
    _request.isServer ? _prepareServer() : _prepareClient();
  }

  late final int _connection = _sslNew(_context.context);

  /// What the library reads and writes, which is [_transport].
  final int _buffer = _bufferNew(_method);
  final _transport = _MemoryTransport();

  static const _asksAgain = 0x9;

  static final int _method = () {
    const anyKind = 0x400;
    final result = _methodNew(anyKind, addressOf(toCString('dartc')));
    void set(String part, int code) =>
        callFunction(_addressIn(_crypto, 'BIO_meth_set_$part'), result, code);
    set(
      'read',
      Pointer.fromFunction<Int Function(IntPtr, IntPtr, Int)>(_give, 0).address,
    );
    set(
      'write',
      Pointer.fromFunction<Int Function(IntPtr, IntPtr, Int)>(_take, 0).address,
    );
    set(
      'ctrl',
      Pointer.fromFunction<Long Function(IntPtr, Int, Long, IntPtr)>(
        _answer,
        0,
      ).address,
    );
    return result;
  }();

  static int _give(int buffer, int address, int size) =>
      _current!._transport.give(address, size);

  static int _take(int buffer, int address, int size) {
    _current!._transport.take(address, size);
    return size;
  }

  static int _answer(int buffer, int question, int number, int place) {
    const isAtEnd = 2;
    const flush = 11;
    return switch (question) {
      isAtEnd when _current!._transport.isOver => 1,
      flush => 1,
      _ => 0,
    };
  }

  static const _verifyPeer = 1;
  static const _failWithout = 2;

  void _prepareServer() {
    _sslSetServer(_connection);
    if (!_request.requestsCertificate && !_request.requiresCertificate) return;
    _sslSetVerify(
      _connection,
      _verifyPeer | (_request.requiresCertificate ? _failWithout : 0),
      0,
    );
    // The connection takes the names over.
    final names = _stackNew();
    for (var i = 0; i < _stackCount(_context.authorities); i++) {
      _stackPush(names, _nameCopy(_stackValue(_context.authorities, i)));
    }
    _sslSetAuthorityNames(_connection, names);
  }

  void _prepareClient() {
    const setHost = 55;
    _sslSetClient(_connection);
    final host = _request.host!;
    final name = toCString(host);
    final parameters = _sslParameters(_connection);
    // Only names tell a server whom the client wants.
    if (parseAddress(host) == null) {
      _sslControl(_connection, setHost, 0, addressOf(name));
      _parametersSetHost(parameters, addressOf(name), 0);
    } else {
      _parametersSetAddress(parameters, addressOf(name));
    }
    // The program may still accept a certificate that the library does not.
    if (_request.acceptsAnyway == null) {
      _sslSetVerify(_connection, _verifyPeer, 0);
    }
    if (_request.protocols.isEmpty) return;
    final protocols = Uint8List.fromList([
      for (final protocol in _request.protocols) ...[
        protocol.length,
        ...utf8.encode(protocol),
      ],
    ]);
    _sslSetAlpn(_connection, startOf(protocols), protocols.length);
  }

  /// The session that the library works for. It calls the functions below only
  /// while one of its own runs.
  static _OpenSslSession? _current;

  static final int _chooser =
      Pointer.fromFunction<
            Int Function(IntPtr, IntPtr, IntPtr, IntPtr, UnsignedInt, IntPtr)
          >(_choose, _isIgnored)
          .address;
  static const _isIgnored = 3;

  /// Chooses the first protocol of ours that is among those of the client,
  /// each of which has its length in front.
  static int _choose(
    int connection,
    int result,
    int resultSize,
    int offered,
    int size,
    int context,
  ) {
    for (final protocol in _current!._request.protocols) {
      for (var at = offered; at < offered + size; at += 1 + loadUint8(at)) {
        final length = loadUint8(at);
        if (utf8.decode(bytesAt(at + 1, length), allowMalformed: true) !=
            protocol) {
          continue;
        }
        store64(result, at + 1);
        store8(resultSize, length);
        return 0;
      }
    }
    return _isIgnored;
  }

  static final int _keyLogger =
      Pointer.fromFunction<Void Function(IntPtr, IntPtr)>(_log).address;

  static void _log(int connection, int line) =>
      _current!._request.keyLog?.call('${textAt(line)}\n');

  int _run(int Function() operation) {
    _current = this;
    // An old error would pass for one of the operation.
    if (_errorPeek() != 0) _errorClear();
    try {
      return operation();
    } finally {
      _current = null;
    }
  }

  @override
  void receive(Uint8List data) => _transport.receive(data);

  @override
  void receiveEnd() {
    _transport.isOver = true;
    _bufferClearFlags(_buffer, _asksAgain);
  }

  @override
  Uint8List? takeOutput() => _transport.takeOutput();

  static const _wantsRead = 2;
  static const _isAtEnd = 6;

  @override
  bool shakeHands() {
    final result = _run(() => _sslDoHandshake(_connection));
    final isDone = result == 1;
    if (isDone || _sslError(_connection, result) == _wantsRead) {
      // A client judges before what it wrote, its certificate with it, is sent.
      if (isDone || !_request.isServer) _judge();
      return isDone;
    }
    final verdict = _sslVerifyResult(_connection);
    throw verdict == 0
        ? OpenSsl._failure('Handshake error')
        : _distrust(verdict);
  }

  void _judge() {
    if (certificate != null) return;
    final reference = _sslPeerCertificate(_connection);
    if (reference == 0) return;
    final peer = certificate = OpenSsl._certificateBytes(reference);
    final verdict = _sslVerifyResult(_connection);
    if (verdict != 0 && !_request.acceptsAnyway!(peer)) {
      _transport.takeOutput();
      throw _distrust(verdict);
    }
  }

  static TlsFailure _distrust(int verdict) => TlsFailure(
    'The certificate is not trusted',
    reason: textAt(_verifyDescribe(verdict)),
    code: verdict,
    isDistrust: true,
  );

  @override
  Uint8List? certificate;

  @override
  String? get protocol {
    // A pointer and a length.
    final result = Bytes(16);
    _sslAlpn(_connection, addressOf(result), addressOf(result) + 8);
    final length = result.getInt32(8);
    return length == 0
        ? null
        : utf8.decode(bytesAt(result.getInt64(0), length));
  }

  @override
  Uint8List? read(int most) {
    var length = 0;
    final result = _decrypted(
      most,
      (address, size) =>
          length = _run(() => _sslReadData(_connection, address, size)),
    );
    if (result != null) return result;
    return switch (_sslError(_connection, length)) {
      _wantsRead => Uint8List(0),
      _isAtEnd => null,
      _ => throw OpenSsl._failure('Cannot read secure data'),
    };
  }

  @override
  void write(Uint8List data) {
    final result = _run(
      () => _transport.write(
        data,
        (address, size) => _sslWriteData(_connection, address, size),
      ),
    );
    if (result <= 0) throw OpenSsl._failure('Cannot write secure data');
  }

  @override
  void end() => _run(() => _sslShutdown(_connection));

  // The connection owns its buffer.
  @override
  void close() => _sslFree(_connection);
}

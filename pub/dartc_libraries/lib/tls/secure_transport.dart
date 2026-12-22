part of 'tls.dart';

/// What [create] writes to a pointer that it gets the address of.
int _written(void Function(int place) create) {
  final result = Bytes(8);
  create(addressOf(result));
  return result.getInt64(0);
}

TlsFailure _securityFailure(int code, String message) {
  final text = _securityText(code, 0);
  final reason = text == 0 ? '' : cf.readString(text);
  if (text != 0) cf.release(text);
  return TlsFailure(message, reason: reason, code: code);
}

void _checkSecurity(int code, String message) {
  if (code != 0) throw _securityFailure(code, message);
}

/// The library of macOS. It knows TLS up to 1.2, so that a context that needs
/// 1.3 fails there. A server chooses no protocol, and nobody gets the keys.
final class _SecureTransport() extends TlsLibrary {
  @override
  Uint8List decryptKey(PemPart pem, String password) {
    final cipher = pem.headers.isEmpty
        ? _KeyCipher.ofPkcs8(pem.data, password)
        : _KeyCipher.ofPem(pem, password);
    return cipher?.decrypt() ?? _importKey(pem.text, password);
  }

  /// Lets the system read a key with one of the ciphers of old files.
  Uint8List _importKey(String pem, String password) {
    final data = cf.makeData(utf8.encode(pem));
    final secret = cf.makeString(password);
    final canLeave = cf.makeArray([
      cf.retain(cf.constant(_security, 'kSecAttrIsExtractable')),
    ]);
    final parameters = Bytes(56)
      ..set64(8, secret)
      ..set64(48, canLeave);
    var status = 0;
    final items = _written((place) {
      status = _itemImport(data, 0, 0, 0, 0, addressOf(parameters), 0, place);
    });
    [data, secret, canLeave].forEach(cf.release);
    if (items == 0) throw _securityFailure(status, _wrongPassword.message);
    final key = _exportKey(cf.readArray(items).first);
    cf.release(items);
    return key;
  }

  static Uint8List _exportKey(int key) {
    final data = _keyData(key, 0);
    if (data == 0) throw const TlsFailure('The key cannot be read');
    final bytes = cf.readData(data);
    cf.release(data);
    return bytes;
  }

  @override
  (List<Uint8List>, Uint8List?) readBundle(Uint8List data, String password) {
    const onlyMemory = 'kSecImportToMemoryOnly';
    if (!_security.providesSymbol(onlyMemory)) {
      throw const TlsFailure(
        'Before macOS 15 the system keeps what it reads from PKCS #12. '
        'Use PEM instead',
      );
    }
    final bundle = cf.makeData(data);
    final secret = cf.makeString(password);
    final options = cf.makeDictionary({
      cf.constant(_security, 'kSecImportExportPassphrase'): secret,
      cf.constant(_security, onlyMemory): cf.constant(
        cf.foundation,
        'kCFBooleanTrue',
      ),
    });
    var status = 0;
    final items = _written((place) {
      status = _bundleImport(bundle, options, place);
    });
    [bundle, secret, options].forEach(cf.release);
    if (status != 0) throw _securityFailure(status, 'Cannot read PKCS #12');

    final certificates = <Uint8List>[];
    Uint8List? key;
    for (final item in cf.readArray(items)) {
      final chain = cf.dictionaryValue(
        item,
        cf.constant(_security, 'kSecImportItemCertChain'),
      );
      if (chain != 0) certificates.addAll(_certificatesOf(chain));
      final identity = cf.dictionaryValue(
        item,
        cf.constant(_security, 'kSecImportItemIdentity'),
      );
      if (identity == 0) continue;
      final reference = _written((place) => _identityKey(identity, place));
      key = _exportKey(reference);
      cf.release(reference);
    }
    cf.release(items);
    return (certificates, key);
  }

  static List<Uint8List> _certificatesOf(int array) => [
    for (final certificate in cf.readArray(array))
      _certificateBytes(certificate),
  ];

  static Uint8List _certificateBytes(int certificate) {
    final data = _certificateData(certificate);
    final bytes = cf.readData(data);
    cf.release(data);
    return bytes;
  }

  @override
  _TransportIdentity _prepare(TlsIdentity identity) =>
      _TransportIdentity(identity);

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _TransportSession(identity, native as _TransportIdentity, request);
}

/// The objects of the system for an identity, or 0 for those that it lacks.
final class _TransportIdentity(TlsIdentity identity) {
  /// The key with its certificate, and those that lead to an authority.
  final int own = _own(identity);
  final int anchors = _certificates(identity.trusted);
  final int authorities = _certificates(identity.authorities);

  static int _certificate(Uint8List der) {
    final data = cf.makeData(der);
    final certificate = _certificateCreate(0, data);
    cf.release(data);
    if (certificate == 0) throw _Der._wrong;
    return certificate;
  }

  static int _certificates(List<Uint8List> all) => all.isEmpty
      ? 0
      : cf.makeArray([for (final der in all) _certificate(der)]);

  static int _own(TlsIdentity identity) {
    final key = identity.key;
    if (key == null || identity.chain.isEmpty) return 0;
    final owner = _certificate(identity.chain.first);
    final reference = _keyOf(_PrivateKey(key), identity.chain.first);
    final own = _identityCreate(0, owner, reference);
    cf.release(owner);
    cf.release(reference);
    if (own == 0) {
      throw const TlsFailure('The private key belongs to no certificate');
    }
    return cf.makeArray([
      own,
      for (final der in identity.chain.skip(1)) _certificate(der),
    ]);
  }

  static int _keyOf(_PrivateKey key, Uint8List owner) {
    final data = cf.makeData(
      key.isRsa
          ? key._data
          : Uint8List.fromList([
              ...Certificate(owner)._publicKey,
              ...key._secret,
            ]),
    );
    final attributes = cf.makeDictionary({
      cf.constant(_security, 'kSecAttrKeyClass'): cf.constant(
        _security,
        'kSecAttrKeyClassPrivate',
      ),
      cf.constant(_security, 'kSecAttrKeyType'): cf.constant(
        _security,
        key.isRsa ? 'kSecAttrKeyTypeRSA' : 'kSecAttrKeyTypeECSECPrimeRandom',
      ),
    });
    final reference = _keyCreate(data, attributes, 0);
    cf.release(data);
    cf.release(attributes);
    if (reference == 0) throw const TlsFailure('Wrong private key');
    return reference;
  }
}

final class _TransportSession(
  final TlsIdentity _identity,
  final _TransportIdentity _objects,
  final TlsRequest _request,
) extends TlsSession {
  this {
    if (_identity.needsTls13) {
      throw const TlsFailure('The system does not know TLS 1.3');
    }
    if (_request.keyLog != null) {
      throw UnsupportedError('The system does not tell the keys');
    }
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
          _judge();
        case _:
          throw _securityFailure(status, 'Handshake error');
      }
    }
    return true;
  }

  @override
  Uint8List? certificate;

  @override
  String? get protocol => _request.isServer ? null : _protocols.singleOrNull;

  void _judge() {
    final trust = _written((place) => _sslTrust(_context, place));
    // The client has no certificate, which was only requested.
    if (trust == 0) return;
    final chain = _trustChain(trust);
    if (chain != 0) {
      certificate = _SecureTransport._certificatesOf(chain).firstOrNull;
      cf.release(chain);
    }
    final host = _request.host;
    final name = host == null ? 0 : cf.makeString(host);
    final policy = _policyCreate(host == null ? 0 : 1, name);
    _trustSetPolicies(trust, policy);
    cf.release(policy);
    if (name != 0) cf.release(name);
    // The program must not wait for other servers here.
    _trustSetNetwork(trust, 0);
    final anchors = _objects.anchors;
    if (anchors != 0) _trustSetAnchors(trust, anchors);
    if (!_identity.withSystemRoots) {
      if (anchors == 0) _trustNobody(trust);
      _trustSetOnlyAnchors(trust, 1);
    }
    var isTrusted = false;
    final error = _written((place) {
      isTrusted = _trustEvaluate(trust, place) != 0;
    });
    cf.release(trust);
    if (isTrusted) return;
    final failure = _distrust(error);
    final accepts = _request.acceptsAnyway;
    if (certificate == null || accepts == null || !accepts(certificate!)) {
      throw failure;
    }
  }

  static void _trustNobody(int trust) {
    final nobody = cf.makeArray(const []);
    _trustSetAnchors(trust, nobody);
    cf.release(nobody);
  }

  static TlsFailure _distrust(int error) {
    final text = cf.errorText(error);
    final failure = TlsFailure(
      'The certificate is not trusted',
      reason: cf.readString(text),
      code: cf.errorCode(error),
      isDistrust: true,
    );
    cf.release(text);
    cf.release(error);
    return failure;
  }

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

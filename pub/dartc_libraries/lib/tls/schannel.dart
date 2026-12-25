part of 'tls.dart';

TlsFailure _schannelFailure(
  int status,
  String message, {
  bool isDistrust = false,
}) {
  final code = status.toUnsigned(32);
  return TlsFailure(
    message,
    reason: errorMessage(code),
    code: code,
    isDistrust: isDistrust,
  );
}

/// Schannel, the library of Windows. It tells nobody the keys.
final class _Schannel() extends _OwnFormats {
  @override
  TlsAbilities? abilities({required bool isServer}) =>
      const TlsAbilities('Schannel', newest: .tls13);

  @override
  _SchannelIdentity _prepare(TlsIdentity identity) =>
      _SchannelIdentity(identity);

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _SchannelSession(identity, native as _SchannelIdentity, request);
}

/// The kinds of memory that a call gets or tells of.
abstract final class _Part() {
  static const empty = 0;
  static const data = 1;
  static const token = 2;
  static const rest = 5;
  static const trailer = 6;
  static const header = 7;
  static const protocols = 18;
}

/// The memory that one call works on, in parts.
final class const _Parts(final int _place) {
  static const _header = 16;
  static const _size = 16;
  static const most = 4;
  static const bytes = _header + most * _size;

  /// What a call gets, which is null if there are no parts.
  int get address => loadInt32(_place + 4) == 0 ? 0 : _place;

  void set(List<(int kind, int address, int size)> parts) {
    store32(_place, 0);
    store32(_place + 4, parts.length);
    store64(_place + 8, _place + _header);
    for (final (i, (kind, address, size)) in parts.indexed) {
      final part = _place + _header + i * _size;
      store32(part, size);
      store32(part + 4, kind);
      store64(part + 8, address);
    }
  }

  int sizeOf(int index) => loadUint32(_place + _header + index * _size);
  int startOf(int index) => loadInt64(_place + _header + index * _size + 8);

  /// The part of that [kind], or null.
  int? find(int kind) {
    for (var i = 0; i < loadInt32(_place + 4); i++) {
      if (loadUint32(_place + _header + i * _size + 4) == kind) return i;
    }
    return null;
  }
}

// Each call is over before another one starts.
final _given = _Parts(keepMemory(_Parts.bytes));
final _made = _Parts(keepMemory(_Parts.bytes));

/// Where calls write what nobody asks for.
final _ignored = keepMemory(16);

final class _SchannelSession(
  final TlsIdentity _identity,
  final _SchannelIdentity _objects,
  final TlsRequest _request,
) extends TlsSession {
  static const _incomplete = -0x7ff6fce8; // 0x80090318
  static const _noProtocol = -0x7ff6fc99; // 0x80090367
  static const _continues = 0x90312;
  static const _isOverThere = 0x90317;
  static const _lacksCertificate = 0x90320;
  static const _agreesAgain = 0x90321;

  /// Whether the library does not have the certificate of this side yet, so
  /// that it asks for it before it sends one. A client that may accept what is
  /// not trusted decides about the other side then.
  late var _withholds =
      !_request.isServer &&
      _request.acceptsAnyway != null &&
      _identity.key != null &&
      _identity.chain.isNotEmpty;

  late int _credential = _request.isServer
      ? _objects.forServers
      : _withholds
      ? _objects.forClientsWithoutOwn
      : _objects.forClients;

  /// The handle of the connection, once the library made one.
  final int _context = allocateMemory(16);
  var _hasContext = false;

  /// The name for the server. Only names tell a server whom the client wants.
  late final int _name = switch (_request.host) {
    final host? when parseAddress(host) == null => _permanent.text(host),
    _ => 0,
  };

  late (int address, int size)? _protocols = _request.protocols.isEmpty
      ? null
      : _protocolList(_request.protocols);

  /// What the session needs until it is closed.
  final _permanent = _Lent();

  (int, int) _protocolList(List<String> protocols) {
    const alpn = 2;
    final names = [
      for (final protocol in protocols) ...[
        protocol.length,
        ...utf8.encode(protocol),
      ],
    ];
    final list = Bytes(10 + names.length)
      ..set32(0, 6 + names.length)
      ..set32(4, alpn)
      ..set16(8, names.length);
    for (final (i, byte) in names.indexed) {
      list.set8(10 + i, byte);
    }
    return (_permanent.bytes(list), list.length);
  }

  // What came from the other side and is not used, in memory of C, since the
  // library decrypts in place.
  var _input = 0;
  var _room = 0;
  var _start = 0;
  var _end = 0;
  var _isInputOver = false;

  /// Whether the library can do nothing before more comes.
  late var _waits = _request.isServer;

  @override
  void receive(Uint8List data) {
    final held = _end - _start;
    if (_end + data.length > _room) {
      final from = _input;
      if (held + data.length > _room) {
        _room = 2 * (held + data.length);
        _input = allocateMemory(_room);
      }
      Bytes.at(_input, held).copy(0, Bytes.at(from, _end), _start, held);
      if (from != _input && from != 0) freeMemory(from);
      _start = 0;
      _end = held;
    }
    Bytes.at(
      _input,
      _room,
    ).copy(_end, bytesOf(data), data.offsetInBytes, data.length);
    _end += data.length;
    _waits = false;
  }

  @override
  void receiveEnd() => _isInputOver = true;

  final _output = BytesBuilder(copy: false);

  @override
  Uint8List? takeOutput() => _output.isEmpty ? null : _output.takeBytes();

  /// Lets the library go on with agreeing on keys, with [size] bytes of the
  /// input.
  int _step(int size) {
    final protocols = _hasContext ? null : _protocols;
    _given.set([
      if (size > 0) ...[
        (_Part.token, _input + _start, size),
        (_Part.empty, 0, 0),
      ],
      if (protocols case (final address, final size))
        (_Part.protocols, address, size),
    ]);
    _made.set(const [(_Part.token, 0, 0)]);
    final status = _request.isServer ? _accept() : _connect();
    final answer = _made.startOf(0);
    if (answer != 0) {
      if (status != _noProtocol) {
        _output.add(bytesAt(answer, _made.sizeOf(0)));
      }
      _freeBuffer(answer);
    }
    if (status >= 0) _hasContext = true;
    if (size > 0 &&
        status != _incomplete &&
        status != _noProtocol &&
        status != _lacksCertificate) {
      _useAllButRest();
    }
    return status;
  }

  void _useAllButRest() {
    final rest = _given.find(_Part.rest);
    _start = rest == null ? _end : _end - _given.sizeOf(rest);
  }

  // Both sides of a connection: no repeated or lost records, secrecy, output in
  // memory of the library, and a stream. Their other bits differ.
  static const _common = 0x4 | 0x8 | 0x10 | 0x100;

  int _connect() {
    const withoutOthers = 0x80;
    const tellsErrors = 0x4000;
    const isStream = 0x8000;
    const checksItself = 0x80000;
    return _connectContext(
      _credential,
      _hasContext ? _context : 0,
      _name,
      _common |
          // Else the library would not ask for a certificate that it lacks.
          (_withholds ? 0 : withoutOthers) |
          tellsErrors |
          isStream |
          checksItself,
      0,
      0,
      _given.address,
      0,
      _context,
      _made.address,
      _ignored,
      _ignored + 8,
    );
  }

  int _accept() {
    const asksForCertificate = 0x2;
    const tellsErrors = 0x8000;
    const isStream = 0x10000;
    final asks = _request.requestsCertificate || _request.requiresCertificate;
    return _acceptContext(
      _credential,
      _hasContext ? _context : 0,
      _given.address,
      _common | tellsErrors | isStream | (asks ? asksForCertificate : 0),
      0,
      _context,
      _made.address,
      _ignored,
      _ignored + 8,
    );
  }

  /// Whether both sides still agree on keys.
  var _isAgreeing = true;

  /// Whether the library already went on without a certificate of this side.
  var _goesWithout = false;

  /// Gives false if it needs more from the other side for that.
  bool _agree() {
    while (_isAgreeing) {
      if (_waits) return false;
      switch (_step(_end - _start)) {
        case 0:
          _isAgreeing = false;
        case _continues:
          _waits = _start == _end;
        case _incomplete:
          _waits = true;
        case _lacksCertificate when _withholds:
          _judge();
          _withholds = false;
          _credential = _objects.forClients;
        case _lacksCertificate when !_goesWithout:
          _goesWithout = true;
        // Then the connection has none.
        case _noProtocol when _protocols != null && _request.isServer:
          _protocols = null;
        case final status:
          throw _schannelFailure(status, 'Handshake error');
      }
    }
    return true;
  }

  var _isConnected = false;

  @override
  bool shakeHands() {
    if (_isConnected) return true;
    if (!_agree()) {
      return _isInputOver
          ? throw const TlsFailure('The other side ended the handshake')
          : false;
    }
    _isConnected = true;
    _judge();
    return true;
  }

  void _judge() {
    if (certificate != null) return;
    const certificateOfOther = 0x53;
    final peer = _written(
      (place) => _askContext(_context, certificateOfOther, place),
    );
    if (peer == 0) {
      if (!_request.requiresCertificate) return;
      throw const TlsFailure('The other side has no certificate');
    }
    final der = certificate = bytesAt(
      loadInt64(peer + 8),
      loadUint32(peer + 16),
    );
    final reason = _objects.judge(peer, _request.host);
    _freeCertificate(peer);
    if (reason == 0) return;
    final accepts = _request.acceptsAnyway;
    if (accepts == null || !accepts(der)) {
      throw _schannelFailure(
        reason,
        'The certificate is not trusted',
        isDistrust: true,
      );
    }
  }

  @override
  Uint8List? certificate;

  @override
  String? get protocol {
    const chosenProtocol = 35;
    const isChosen = 1;
    final result = Bytes(264);
    final status = _askContext(_context, chosenProtocol, addressOf(result));
    if (status != 0 || result.getInt32(0) != isChosen) return null;
    final bytes = listOf(result, result.length) as Uint8List;
    return utf8.decode(Uint8List.sublistView(bytes, 9, 9 + bytes[8]));
  }

  /// Whether the connection has a version in which sides cannot agree again on
  /// all of it.
  late final bool _isNew = () {
    const connection = 0x5a;
    const tls13 = 0x3000;
    final result = Bytes(32);
    _askContext(_context, connection, addressOf(result));
    return result.getInt32(0) & tls13 != 0;
  }();

  /// What is decrypted and not read.
  var _text = Uint8List(0);
  var _isOver = false;

  @override
  Uint8List? read(int most) {
    while (_text.isEmpty) {
      if (_isOver) return null;
      if (!_agree() || _start == _end || !_decrypt()) {
        // Others may leave without a word, as most libraries let them.
        if (!_isInputOver) return Uint8List(0);
        _isOver = true;
      }
    }
    final text = _text;
    final end = text.length < most ? text.length : most;
    _text = Uint8List.sublistView(text, end);
    return Uint8List.sublistView(text, 0, end);
  }

  /// Decrypts a record. Gives false if it is not complete.
  bool _decrypt() {
    _given.set([
      (_Part.data, _input + _start, _end - _start),
      for (var i = 1; i < _Parts.most; i++) (_Part.empty, 0, 0),
    ]);
    switch (_decryptMessage(_context, _given.address, 0, 0)) {
      case 0:
        if (_given.find(_Part.data) case final data?) {
          _text = bytesAt(_given.startOf(data), _given.sizeOf(data));
        }
        _useAllButRest();
      case _incomplete:
        return false;
      case _isOverThere:
        _isOver = true;
      case _agreesAgain:
        if (!_isNew && !_identity.allowsRenegotiation) {
          throw const TlsFailure('The other side wants to negotiate again');
        }
        _useAllButRest();
        _isAgreeing = true;
        _waits = false;
      case final status:
        throw _schannelFailure(status, 'Cannot read secure data');
    }
    return true;
  }

  /// How long the parts of a record are, of which the last is the text.
  late final (int header, int trailer, int text) _sizes = () {
    const sizes = 4;
    final result = Bytes(24);
    _askContext(_context, sizes, addressOf(result));
    return (result.getInt32(0), result.getInt32(4), result.getInt32(8));
  }();

  @override
  void write(Uint8List data) {
    final (header, trailer, most) = _sizes;
    final record = allocateMemory(header + most + trailer);
    try {
      for (var at = 0; at < data.length; at += most) {
        final left = data.length - at;
        final size = left < most ? left : most;
        final text = record + header;
        Bytes.at(
          text,
          size,
        ).copy(0, bytesOf(data), data.offsetInBytes + at, size);
        _given.set([
          (_Part.header, record, header),
          (_Part.data, text, size),
          (_Part.trailer, text + size, trailer),
          (_Part.empty, 0, 0),
        ]);
        final status = _encryptMessage(_context, 0, _given.address, 0);
        if (status != 0) {
          throw _schannelFailure(status, 'Cannot write secure data');
        }
        _output.add(
          bytesAt(
            record,
            _given.sizeOf(0) + _given.sizeOf(1) + _given.sizeOf(2),
          ),
        );
      }
    } finally {
      freeMemory(record);
    }
  }

  @override
  void end() {
    if (!_isConnected) return;
    const endsWrites = 1;
    store32(_ignored, endsWrites);
    _given.set([(_Part.token, _ignored, 4)]);
    if (_controlContext(_context, _given.address) == 0) _step(0);
  }

  @override
  void close() {
    if (_hasContext) _deleteContext(_context);
    freeMemory(_context);
    if (_input != 0) freeMemory(_input);
    _permanent.free();
  }
}

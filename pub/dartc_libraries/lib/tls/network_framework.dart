part of 'tls.dart';

late DynamicLibrary _network;

/// Network.framework, which knows TLS 1.3. It has no function to serve on a
/// connection that another socket took, and tells nobody the keys.
final class _NetworkFramework._() extends _SecurityLibrary {
  /// Null if the system lacks what a connection here needs.
  static _NetworkFramework? load() {
    const path = '/System/Library/Frameworks/Network.framework/Network';
    try {
      _network = DynamicLibrary.open(path);
    } on ArgumentError {
      return null;
    }
    return _network.providesSymbol('nw_framer_create_definition') &&
            _security.providesSymbol(
              'sec_protocol_options_set_min_tls_protocol_version',
            )
        ? _NetworkFramework._()
        : null;
  }

  @override
  TlsAbilities? abilities({required bool isServer}) =>
      isServer ? null : const TlsAbilities('Network.framework', newest: .tls13);

  @override
  TlsSession _connect(
    TlsIdentity identity,
    Object native,
    TlsRequest request,
  ) => _NetworkSession(identity, native as _SecurityIdentity, request);
}

/// A connection of Network.framework. TLS stands there between two framers,
/// protocols of this program. The lower sends the output here and takes the
/// input from here, so nothing reaches the network below it. The upper does so
/// with what is not encrypted. Both and TLS run in one call of the library.
final class _NetworkSession(super._identity, super._objects, super._request)
    extends _SecuritySession {
  this {
    _connectionSetQueue(_connection, _queue);
    _pass(
      _block(_stateCode, [_place, _errorCode]),
      (block) => _connectionSetState(_connection, block),
    );
    // Until the connection is cancelled it has threads that tell it things.
    holdProgram();
    _connectionStart(_connection);
  }

  static final _stateCode =
      codeForThreads<IntPtr Function(IntPtr, IntPtr, IntPtr)>(_onState);
  static final _startCode = codeForThreads<IntPtr Function(IntPtr, IntPtr)>(
    _onStart,
  );
  static final _bytesCode = codeForThreads<IntPtr Function(IntPtr, IntPtr)>(
    _onBytes,
  );
  static final _pieceCode =
      codeForThreads<IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr)>(_onPiece);
  static final _questionCode =
      codeForThreads<IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr)>(
        _onQuestion,
      );
  static final _writeCode = codeForThreads<IntPtr Function(IntPtr)>(
    _deliverOutput,
  );
  static final _inputCode = codeForThreads<IntPtr Function(IntPtr)>(
    _deliverInput,
  );
  static final _endCode =
      codeForThreads<IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)>(
        _onEnd,
      );
  static final _passCode = codeForThreads<IntPtr Function(IntPtr)>(_passOn);
  static final _quietCode = codeForThreads<IntPtr Function(IntPtr)>(_onQuiet);

  static final _errorCode = _addressIn(_network, 'nw_error_get_error_code');
  static final _dispatchAsync = _addressIn(_process, 'dispatch_async_f');

  /// What [_deliverInput] calls.
  static final _inputFunctions = [
    _addressIn(_network, 'nw_framer_message_create'),
    _addressIn(_network, 'nw_framer_deliver_input'),
    _addressIn(_network, 'nw_release'),
    _addressIn(_process, 'free'),
  ];

  /// What [_deliverOutput] calls.
  static final _outputFunctions = [
    _addressIn(_network, 'nw_framer_write_output_data'),
    _addressIn(_process, 'dispatch_release'),
  ];

  late final int _place = placeForC(mailbox, addReceiver(_receiver));
  late final _receiver = _NetworkReceiver(this);

  final int _queue = _queueCreate(0, 0);
  late final int _connection = _connect();

  int _connect() {
    const loopback = 4;
    // Nobody is asked for this address.
    final (host, port) = (toCString('127.0.0.1'), toCString('9'));
    final endpoint = _endpointCreate(addressOf(host), addressOf(port));
    int setting(String name) => loadInt64(
      _addressIn(_network, '_nw_parameters_configure_protocol_$name'),
    );
    final parameters = _parametersCreate(
      setting('disable'),
      setting('default_configuration'),
    );
    _parametersSetInterface(parameters, loopback);
    final stack = _parametersStack(parameters);
    final protocols = [
      _framerFor(_Event.below, _Event.output, 'output'),
      _options(),
      _framerFor(_Event.above, _Event.content, 'input'),
    ];
    for (final protocol in protocols) {
      _stackPrepend(stack, protocol);
    }
    final connection = _connectionCreate(endpoint, parameters);
    [endpoint, parameters, stack, ...protocols].forEach(_networkRelease);
    return connection;
  }

  /// A protocol that tells [started] with its place, and each part of its
  /// [bytes], which are its input or output, as an event of [kind].
  int _framerFor(int started, int kind, String bytes) {
    final name = toCString('dartc');
    final onStart = _block(_startCode, [
      _place,
      started,
      _addressIn(_network, 'nw_retain'),
      _addressIn(_network, 'nw_framer_set_${bytes}_handler'),
      ..._block(_bytesCode, [
        _addressIn(_network, 'nw_framer_parse_$bytes'),
        ..._block(_pieceCode, [_place, kind]),
      ]),
    ]);
    final definition = _pass(
      onStart,
      (block) => _framerDefine(addressOf(name), 0, block),
    );
    final options = _framerOptions(definition);
    _networkRelease(definition);
    return options;
  }

  int _options() {
    const tls12 = 0x303;
    const tls13 = 0x304;
    final result = _tlsOptions();
    final options = _tlsSecurity(result);
    _tlsSetLeastVersion(options, _identity.needsTls13 ? tls13 : tls12);
    // The system would ask nobody again whether to trust the other side.
    _tlsSetResumption(options, 0);
    _tlsSetRenegotiation(options, _identity.allowsRenegotiation ? 1 : 0);
    final host = _request.host!;
    // Only names tell a server whom the client wants.
    if (parseAddress(host) == null) {
      _tlsSetHost(options, addressOf(toCString(host)));
    }
    for (final protocol in _request.protocols) {
      _tlsAddProtocol(options, addressOf(toCString(protocol)));
    }
    if (_objects.credential case final credential when credential != 0) {
      _tlsSetIdentity(options, credential);
    }
    _pass(
      _block(_questionCode, [
        _place,
        _addressIn(_security, 'sec_retain'),
        _addressIn(_process, '_Block_copy'),
      ]),
      (block) => _tlsSetJudge(options, block, _queue),
    );
    _securityRelease(options);
    return result;
  }

  static final _blockKind = _addressIn(_process, '_NSConcreteStackBlock');
  static final _shapes = <int, int>{};

  /// The words of a block that calls the function at [code], and that whoever
  /// keeps it copies. C compilers [make the same][1].
  ///
  /// [1]: https://clang.llvm.org/docs/Block-ABI-Apple.html
  static List<int> _block(int code, List<int> words) {
    final size = _captured + 8 * words.length;
    final shape = _shapes[size] ??= () {
      final address = keepMemory(16);
      store64(address + 8, size);
      return address;
    }();
    return [_blockKind, 0, code, shape, ...words];
  }

  /// Gives [use] the address of [block], which is good until that returns.
  static T _pass<T>(List<int> block, T Function(int address) use) {
    // What [use] does could move an object.
    final address = allocateMemory(8 * block.length);
    for (var i = 0; i < block.length; i++) {
      store64(address + 8 * i, block[i]);
    }
    final result = use(address);
    freeMemory(address);
    return result;
  }

  /// The places below and above TLS, or 0 until the connection reaches them.
  int _framer = 0;
  int _upper = 0;

  /// What came before.
  final _early = <(Uint8List, bool)>[];

  final _output = BytesBuilder(copy: false);

  @override
  void receive(Uint8List data) => _give(data, isEnd: false);

  @override
  void receiveEnd() {
    _isInputOver = true;
    _give(Uint8List(0), isEnd: true);
    _askForQuiet();
  }

  void _give(Uint8List data, {required bool isEnd}) {
    if (_isCancelled) return;
    if (_framer == 0) return _early.add((data, isEnd));
    final length = data.length;
    final address = allocateMemory(length + 1);
    Bytes.at(
      address,
      length,
    ).copy(0, bytesOf(data), data.offsetInBytes, length);
    _pass(
      _block(_inputCode, [
        _framer,
        address,
        length,
        isEnd ? 1 : 0,
        ..._inputFunctions,
      ]),
      (block) => _framerRun(_framer, block),
    );
  }

  /// Whether the other side sends nothing more. The library does not tell when
  /// that is too early, so this asks whether it has something left to say.
  var _isInputOver = false;
  var _questions = 0;

  void _askForQuiet() {
    if (!_isInputOver || _framer == 0 || _isCancelled) return;
    _questions++;
    _pass(
      _block(_passCode, [_place, _dispatchAsync, _queue, _quietCode]),
      (block) => _framerRun(_framer, block),
    );
  }

  @override
  Uint8List? takeOutput() => _output.isEmpty ? null : _output.takeBytes();

  void _handle(int message) {
    final first = loadInt64(message + _eventFirst);
    final second = loadInt64(message + _eventSecond);
    switch (loadInt64(message + _eventKind)) {
      case _Event.below:
        _framer = first;
        for (final (data, isEnd) in _early) {
          _give(data, isEnd: isEnd);
        }
        _early.clear();
        _askForQuiet();
      case _Event.above:
        _upper = first;
      case _Event.output:
        _output.add(bytesAt(message + _eventBytes, first));
      case _Event.state:
        _enter(first & 0xffffffff, second.toSigned(32));
      case _Event.question:
        _question = (first, second);
      case _Event.content:
        _content.add(bytesAt(message + _eventBytes, first));
      case _Event.end:
        _isOver = true;
      case _Event.written:
        _writes--;
        _cancelIfDone();
      case _Event.quiet:
        if (--_questions == 0) _endInput();
    }
    onProgress?.call();
  }

  void _enter(int state, int code) {
    const waiting = 1;
    const ready = 3;
    const failed = 4;
    const cancelled = 5;
    switch (state) {
      case ready:
        _isConnected = true;
        protocol = _chosenProtocol();
        // The library decrypts as long as somebody waits. The upper framer keeps
        // all bytes, so that this gets the end alone.
        _pass(
          _block(_endCode, [_place]),
          (block) => _connectionReceive(_connection, 1, 1, block),
        );
      // It waits for another chance, which nobody wants.
      case waiting || failed:
        _failure ??=
            _rejection ??
            _securityFailure(
              code,
              _isConnected ? 'Cannot read secure data' : 'Handshake error',
            );
        _cancelIfDone();
      case cancelled:
        _release();
    }
  }

  TlsFailure? _failure;
  var _isConnected = false;

  /// Who asks whether to trust the other side, and where the answer goes.
  (int, int)? _question;
  TlsFailure? _rejection;

  @override
  bool shakeHands() {
    if (_question case (final trust, final answer)?) {
      _question = null;
      _answer(trust, answer);
    }
    if (_failure case final failure?) throw failure;
    return _isConnected;
  }

  void _answer(int trust, int answer) {
    final reference = _securityTrust(trust);
    _securityRelease(trust);
    try {
      _judge(reference);
    } on TlsFailure catch (failure) {
      // The other side is told first.
      _rejection = failure;
    }
    callFunction(loadInt64(answer + 16), answer, _rejection == null ? 1 : 0);
    _blockRelease(answer);
    _askForQuiet();
  }

  @override
  String? protocol;

  String? _chosenProtocol() {
    final definition = _tlsDefinition();
    final metadata = _connectionMetadata(_connection, definition);
    final result = _tlsResult(metadata);
    final name = _tlsProtocol(result);
    final chosen = name == 0 ? null : textAt(name);
    _securityRelease(result);
    _networkRelease(metadata);
    _networkRelease(definition);
    return chosen;
  }

  /// What was decrypted and not read yet.
  final _content = <Uint8List>[];
  var _isOver = false;

  /// The other side went away without a word, as most libraries let it.
  void _endInput() {
    if (_isConnected) {
      _isOver = true;
    } else if (_question == null) {
      _failure ??=
          _rejection ??
          const TlsFailure('Connection ended during the handshake');
    }
  }

  @override
  Uint8List? read(int most) {
    if (_content.isEmpty) {
      if (_isOver) return null;
      if (_failure case final failure?) throw failure;
      return Uint8List(0);
    }
    final first = _content.first;
    if (first.length <= most) return _content.removeAt(0);
    _content[0] = Uint8List.sublistView(first, most);
    return Uint8List.sublistView(first, 0, most);
  }

  /// How many writes the library works on.
  var _writes = 0;

  @override
  void write(Uint8List data) {
    if (_failure case final failure?) throw failure;
    // Nobody frees the bytes, so the library copies them.
    final content = _dataCreate(startOf(data), data.length, 0, 0);
    _writes++;
    _pass(
      _block(_writeCode, [_place, _upper, content, ..._outputFunctions]),
      (block) => _framerRun(_upper, block),
    );
  }

  /// The library tells the end only when it closes. If the other side may still
  /// send, only the connection below tells it.
  @override
  void end() {
    if (_isOver) close();
  }

  var _isClosing = false;
  var _isCancelled = false;
  var _isGone = false;

  @override
  bool get isBusy => _writes > 0 && _failure == null || _isClosing && !_isGone;

  @override
  void close() {
    _isClosing = true;
    _cancelIfDone();
  }

  void _cancelIfDone() {
    if (!_isClosing || _isCancelled) return;
    if (_writes > 0 && _isConnected && _failure == null) return;
    _isCancelled = true;
    _connectionCancel(_connection);
  }

  /// The library calls nothing more.
  void _release() {
    _isGone = true;
    if (_question case (final trust, final answer)?) {
      _securityRelease(trust);
      _blockRelease(answer);
    }
    if (_framer != 0) _networkRelease(_framer);
    if (_upper != 0) _networkRelease(_upper);
    _networkRelease(_connection);
    _dispatchRelease(_queue);
    removeReceiver(_receiver);
    letProgramEnd();
  }
}

final class _NetworkReceiver(final _NetworkSession _session) extends Receiver {
  @override
  void receive(int message) => _session._handle(message);
}

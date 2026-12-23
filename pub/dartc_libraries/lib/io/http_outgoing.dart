part of 'io.dart';

/// What tells the peer where a body ends.
enum _Framing() {
  none,
  length,
  chunks,
  connection,
}

/// A message to a peer.
abstract base class _OutgoingMessage(
  final _Headers _fields,
  final _MessageWriter _writer,
) extends _IOSink {
  this : super(_writer, latin1) {
    _writer._message = this;
  }

  /// The head is written, and the headers are fixed.
  var _isBegun = false;

  HttpHeaders get headers => _fields;

  final cookies = <Cookie>[];

  var bufferOutput = true;

  int get contentLength => _fields.contentLength;
  set contentLength(int length) => _fields.contentLength = length;

  bool get persistentConnection => _fields.persistentConnection;
  set persistentConnection(bool isPersistent) =>
      _fields.persistentConnection = isPersistent;

  String get _startLine;

  /// The coding of text without a header that tells it.
  Encoding get _defaultEncoding;

  /// The coding of text for a character set that nobody knows.
  Encoding _unknownEncoding(String charset);

  Encoding? _encoding;

  @override
  Encoding get encoding => _encoding ??= switch (_fields.contentType) {
    null => _defaultEncoding,
    ContentType(:final charset?) =>
      Encoding.getByName(charset) ?? _unknownEncoding(charset),
    _ => latin1,
  };

  @override
  set encoding(Encoding encoding) => throw UnsupportedError(
    'The character set of the header content-type tells the encoding',
  );

  @override
  void write(Object? object) {
    if (!_isBegun) _encoding = null;
    super.write(object);
  }

  /// Completes the headers for a body that is empty or not.
  _Framing _frame({required bool isEmpty});

  /// The usual choice for a peer that knows chunks or not.
  _Framing _frameBody({required bool isEmpty}) {
    if (isEmpty && contentLength < 0) contentLength = 0;
    if (contentLength >= 0) return .length;
    if (_fields._minor > 0) {
      _fields.chunkedTransferEncoding = true;
      return .chunks;
    }
    persistentConnection = false;
    return .connection;
  }

  /// What the bytes of the body go through.
  RawZLibFilter? _makeFilter(_Framing framing) => null;

  /// All was given to the socket.
  void _sent();

  /// Whether nobody hears of [error].
  bool _hides(Object error) => false;

  /// Nothing more goes to the socket.
  void _failed(Object error, StackTrace trace);

  @override
  Future<void> _drain() => _settle().then((_) => _writer.flush());

  @override
  Future close() {
    _checkFree();
    if (!_isClosed) _writer.begin(isEmpty: _additions == null);
    return super.close();
  }
}

/// Writes a message to a socket.
final class _MessageWriter(final Socket _socket)
    implements StreamConsumer<List<int>> {
  late final _OutgoingMessage _message;

  var _framing = _Framing.none;
  RawZLibFilter? _filter;
  var _count = 0;

  /// What the socket gets at once.
  final _buffer = BytesBuilder();
  static const _mostBuffered = 1 << 13;

  /// What goes to the socket.
  late final _out = StreamController<List<int>>(
    onPause: () => _source?.pause(),
    onResume: () {
      _source?.resume();
      _drained?.complete();
      _drained = null;
    },
    sync: true,
  );
  late final Future<void> _delivery = _socket.addStream(_out.stream);

  /// Completes when the socket takes more.
  Completer<void>? _drained;

  // The stream that is being written.
  StreamSubscription<List<int>>? _source;
  Completer<void>? _added;

  /// Whether nothing more can be written, and why, if somebody has to know.
  var _isOver = false;
  (Object, StackTrace)? _failure;

  void _check() {
    if (_failure case (final error, final trace)?) {
      Error.throwWithStackTrace(error, trace);
    }
  }

  /// Writes the head.
  void begin({bool isEmpty = false}) {
    if (_message._isBegun || _isOver) return;
    try {
      _framing = _message._frame(isEmpty: isEmpty);
      _filter = _message._makeFilter(_framing);
      _writeHead();
    } catch (error, trace) {
      _fail(error, trace);
    }
    _delivery.then<void>((_) {}, onError: _fail);
  }

  void _writeHead() {
    final head = StringBuffer('${_message._startLine}\r\n');
    _message._fields._write(head);
    head.write('\r\n');
    _buffer.add(latin1.encode('$head'));
    _message
      .._isBegun = true
      .._fields._isFixed = true;
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    begin();
    if (_isOver) {
      return switch (_failure) {
        (final error, final trace) => .error(error, trace),
        null => .value(),
      };
    }
    final added = _added = Completer();
    _source = stream.listen(
      _write,
      onError: _fail,
      onDone: () {
        _source = _added = null;
        added.complete();
      },
    );
    if (_out.hasListener && _out.isPaused) _source?.pause();
    return added.future;
  }

  void _write(List<int> data) {
    if (_isOver || data.isEmpty) return;
    _count += data.length;
    if (_framing == .length && _count > _message.contentLength) {
      return _fail(
        const HttpException('The body is longer than its Content-Length'),
        StackTrace.current,
      );
    }
    final filter = _filter;
    if (filter == null) {
      _put(data);
    } else {
      filter.process(data, 0, data.length);
      _putFiltered(filter, isFlush: !_message.bufferOutput);
    }
    if (!_message.bufferOutput) _push();
  }

  void _putFiltered(
    RawZLibFilter filter, {
    bool isFlush = true,
    bool isEnd = false,
  }) {
    while (true) {
      final part = filter.processed(flush: isFlush, end: isEnd);
      if (part == null) return;
      if (part.isNotEmpty) _put(part);
    }
  }

  void _put(List<int> part) {
    switch (_framing) {
      case .none:
        return;
      case .chunks:
        _add(latin1.encode('${part.length.toRadixString(16)}\r\n'));
        _add(part);
        _add(const [0x0d, 0x0a]);
      case .length || .connection:
        _add(part);
    }
  }

  void _add(List<int> bytes) {
    if (_buffer.length + bytes.length > _mostBuffered) _push();
    bytes.length < _mostBuffered ? _buffer.add(bytes) : _out.add(bytes);
  }

  void _push() {
    if (_buffer.isNotEmpty && !_out.isClosed) _out.add(_buffer.takeBytes());
  }

  /// Completes when the socket has taken all so far.
  Future<void> flush() async {
    begin();
    if (!_isOver) {
      if (_filter case final filter?) _putFiltered(filter);
      _push();
      if (_out.hasListener && _out.isPaused) {
        await (_drained ??= Completer()).future;
      }
    }
    _check();
  }

  @override
  Future<void> close() async {
    if (!_isOver) {
      if (_framing == .length && _count < _message.contentLength) {
        _fail(
          const HttpException('The body is shorter than its Content-Length'),
          StackTrace.current,
        );
      } else {
        if (_filter case final filter?) _putFiltered(filter, isEnd: true);
        if (_framing == .chunks) _add(const [0x30, 13, 10, 13, 10]);
        _push();
        _out.close();
        try {
          await _delivery;
          return _message._sent();
        } catch (_) {
          // The listener of the delivery knows it.
        }
      }
    }
    _check();
  }

  /// Gives the socket what was written, and leaves it.
  Future<void> release({required bool withHead}) async {
    if (withHead) {
      _writeHead();
      _push();
    }
    _message._isClosed = true;
    if (!_message._done.isCompleted) _message._done.complete();
    _out.close();
    await _delivery;
  }

  void _fail(Object error, StackTrace trace) {
    if (_isOver) return;
    _isOver = true;
    final isHidden = _message._hides(error);
    if (!isHidden) _failure = (error, trace);
    _source?.cancel().ignore();
    if (!_out.isClosed) _out.close();
    _drained?.complete();
    isHidden ? _added?.complete() : _added?.completeError(error, trace);
    _source = _added = _drained = null;
    _message._failed(error, trace);
  }
}

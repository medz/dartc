part of 'io.dart';

final _noBytes = Uint8List(0);

/// Reads the messages that a peer sends one after another.
/// [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112)
abstract base class _HttpConnection(final Socket _socket) {
  this {
    // A message goes out in few parts. The kernel would keep a small last one
    // until the peer has told that the others arrived, which takes it 40 ms.
    _socket.setOption(.tcpNoDelay, true);
  }

  late final StreamSubscription<Uint8List> _input = _socket.listen(
    _take,
    onError: _broken,
    onDone: _ended,
  );

  /// What arrived, of which [_at] bytes were read.
  Uint8List _data = _noBytes;
  var _at = 0;

  // The part of a head that came before, how many bytes its last line has, and
  // whether it has any line.
  final _head = BytesBuilder();
  var _line = 0;
  var _hasLine = false;

  /// The most bytes in the head of a message.
  static const _mostHead = 1 << 20;

  /// The body that is being read.
  _Body? _body;

  /// Whether the next message has to wait.
  var _isBusy = false;

  /// Whether the peer sends no more.
  var _isAtEnd = false;
  var _isReading = false;

  /// Takes the first line and the fields of a message.
  void _received(String line, _Headers headers);

  /// The peer broke the rules of HTTP.
  void _refused(HttpException failure);

  /// The peer sends no more, or the connection failed with [error].
  void _gone([Object? error, StackTrace? trace]);

  /// The last byte of a body was read.
  void _bodyEnded();

  void _take(Uint8List data) {
    _data = data;
    _at = 0;
    _read();
  }

  void _broken(Object error, StackTrace trace) {
    _isAtEnd = true;
    _body?._fail(error, trace);
    _gone(error, trace);
  }

  void _ended() {
    _isAtEnd = true;
    _body?._end(wasCut: _wasCut);
    _gone();
  }

  /// Whether the peer ended in a way that anybody could have.
  /// [Section 9.8](https://www.rfc-editor.org/rfc/rfc9112#section-9.8)
  bool get _wasCut => switch (_socket) {
    _SecureSocket(_raw: _RawSecureSocket(:final _session)) => _session.wasCut,
    _ => false,
  };

  /// Reads what is there as far as somebody wants it.
  void _read() {
    if (_isReading) return;
    _isReading = true;
    try {
      while (_step()) {}
    } on HttpException catch (failure) {
      _data = _noBytes;
      _refused(failure);
    } finally {
      _isReading = false;
    }
    final waits = _data.isNotEmpty || !(_body?._isWanted ?? true);
    if (waits != _input.isPaused) waits ? _input.pause() : _input.resume();
  }

  /// Whether it may go on.
  bool _step() {
    final body = _body;
    if (body == null) {
      return !_isBusy && _data.isNotEmpty && _readHead();
    }
    if (body._isOver) {
      _body = null;
      body._events.close();
      _bodyEnded();
      return true;
    }
    if (!body._isWanted || _data.isEmpty) return false;
    body._read(this);
    return true;
  }

  /// Takes up to [most] bytes.
  Uint8List _next(int most) {
    final end = min(_data.length, _at + most);
    final part = Uint8List.sublistView(_data, _at, end);
    _advance(end);
    return part;
  }

  /// Forgets all before [end].
  void _advance(int end) {
    _at = end;
    if (end < _data.length) return;
    _data = _noBytes;
    _at = 0;
  }

  /// Whether a head ended.
  bool _readHead() {
    final data = _data;
    final start = _at;
    for (var i = start; i < data.length; i++) {
      switch (data[i]) {
        case 0x0a when _line > 0:
          _line = 0;
          _hasLine = true;
        case 0x0a when _hasLine:
          final end = i + 1;
          final Uint8List head;
          if (_head.isEmpty) {
            head = Uint8List.sublistView(data, start, end);
          } else {
            _head.add(Uint8List.sublistView(data, start, end));
            head = _head.takeBytes();
          }
          _advance(end);
          _hasLine = false;
          _parse(head);
          return true;
        case 0x0a || 0x0d:
          break;
        case _:
          _line++;
      }
    }
    _head.add(Uint8List.sublistView(data, start));
    _advance(data.length);
    if (_head.length > _mostHead) {
      throw const HttpException('The head of a message is too long');
    }
    return false;
  }

  /// Reads [head], which ends with an empty line.
  void _parse(Uint8List head) {
    // Empty lines can come first.
    var at = 0;
    while (head[at] == 0x0d || head[at] == 0x0a) {
      at++;
    }
    String? first;
    late final _Headers headers;
    var name = '';
    String? value;
    while (true) {
      final lineEnd = head.indexOf(0x0a, at);
      var end = lineEnd;
      if (end > at && head[end - 1] == 0x0d) end--;
      if (first != null && end > at && _isBlank(head[at])) {
        // A line can go on with the next one, though nobody should do that.
        if (value == null) throw const HttpException('Invalid header');
        value = '$value ${_trimmed(head, at, end)}';
      } else {
        if (value != null) headers._addReceived(name, value);
        if (end == at) break;
        if (first == null) {
          first = _trimmed(head, at, end);
          headers = _Headers(_minorOf(first), _defaultPort);
        } else {
          (name, value) = _field(head, at, end);
        }
      }
      at = lineEnd + 1;
    }
    headers._isFixed = true;
    _received(first!, headers);
  }

  int get _defaultPort => _socket is SecureSocket
      ? HttpClient.defaultHttpsPort
      : HttpClient.defaultHttpPort;

  /// The number after `HTTP/1.` in the first line of a message.
  static int _minorOf(String line) {
    final place = line.startsWith('HTTP/') ? 0 : line.lastIndexOf(' ') + 1;
    if (!line.startsWith('HTTP/1.', place) || line.length < place + 8) {
      throw const HttpException('The peer does not speak HTTP/1');
    }
    return line.codeUnitAt(place + 7) == 0x30 ? 0 : 1;
  }

  static (String, String) _field(Uint8List head, int start, int end) {
    var colon = start;
    while (colon < end && _isTokenUnit(head[colon])) {
      colon++;
    }
    if (colon == start || colon == end || head[colon] != 0x3a) {
      throw const HttpException('Invalid header');
    }
    return (.fromCharCodes(head, start, colon), _trimmed(head, colon + 1, end));
  }

  static String _trimmed(Uint8List head, int start, int end) {
    var from = start;
    var to = end;
    while (from < to && _isBlank(head[from])) {
      from++;
    }
    while (to > from && _isBlank(head[to - 1])) {
      to--;
    }
    for (var i = from; i < to; i++) {
      final unit = head[i];
      if (unit < 0x20 && unit != 9 || unit == 0x7f) {
        throw const HttpException('Invalid byte in the head of a message');
      }
    }
    return .fromCharCodes(head, from, to);
  }

  /// The size of the body that [headers] tell. A negative one means that the
  /// connection ends it.
  /// [Section 6.3](https://www.rfc-editor.org/rfc/rfc9112#section-6.3)
  static _Body _bodyOf(_Headers headers, {required bool isRequest}) {
    final codings = headers._fields[HttpHeaders.transferEncodingHeader]?.values;
    final lengths = headers._fields[HttpHeaders.contentLengthHeader]?.values;
    if (codings != null) {
      final last = codings.last.split(',').last.trim().toLowerCase();
      if (isRequest && (lengths != null || last != 'chunked')) {
        throw const HttpException('The length of the body is not clear');
      }
      return last == 'chunked' ? _ChunkedBody() : _PlainBody(-1);
    }
    if (lengths == null) return _PlainBody(isRequest ? 0 : -1);
    final all = lengths.expand((text) => text.split(',')).toSet();
    final length = all.length == 1 ? _number(all.first.trim()) : null;
    if (length == null) throw const HttpException('Invalid Content-Length');
    return _PlainBody(length);
  }

  static int? _number(String text) =>
      text.isNotEmpty &&
          text.length < 19 &&
          text.codeUnits.every((unit) => unit ^ 0x30 < 10)
      ? int.parse(text)
      : null;

  void _expect(_Body body) {
    _body = body;
    body._events
      ..onListen = _read
      ..onResume = _read
      ..onCancel = body._skip;
    body._wanted = _read;
  }

  /// Gives the socket to somebody else, who first gets what was not read.
  Socket _detach() =>
      _DetachedSocket(_socket, _input, Uint8List.sublistView(_data, _at));
}

/// The bytes of a message.
abstract base class _Body() {
  final _events = StreamController<Uint8List>(sync: true);

  /// Called when more is wanted.
  void Function() _wanted = _nothing;
  static void _nothing() {}

  /// Whether nobody takes the bytes, so that they are dropped.
  var _isSkipped = false;

  bool get _isWanted => _isSkipped || _events.hasListener && !_events.isPaused;

  bool get _isOver;

  /// Reads something of what [connection] has.
  void _read(_HttpConnection connection);

  void _give(Uint8List bytes) {
    if (!_isSkipped) _events.add(bytes);
  }

  void _skip() {
    if (_isSkipped) return;
    _isSkipped = true;
    _wanted();
  }

  /// Drops the bytes unless somebody takes them.
  void _skipUnread() {
    if (!_events.hasListener) _skip();
  }

  void _fail(Object error, StackTrace trace) {
    if (_isSkipped || _events.isClosed) return;
    _events
      ..addError(error, trace)
      ..close();
  }

  /// The peer sends no more. Without the word of a secure one, [wasCut].
  void _end({required bool wasCut}) => _fail(
    const HttpException('The connection closed within a message'),
    StackTrace.current,
  );
}

/// A body of [_left] bytes, or up to the end of the connection if that is
/// negative.
final class _PlainBody(var int _left) extends _Body {
  @override
  bool get _isOver => _left == 0;

  @override
  void _read(_HttpConnection connection) {
    final part = connection._next(_left < 0 ? connection._data.length : _left);
    if (_left > 0) _left -= part.length;
    _give(part);
  }

  @override
  void _end({required bool wasCut}) =>
      _left < 0 && !wasCut ? _events.close() : super._end(wasCut: wasCut);
}

/// A body in chunks, each after its size.
/// [Section 7.1](https://www.rfc-editor.org/rfc/rfc9112#section-7.1)
final class _ChunkedBody() extends _Body {
  /// What is left of the chunk, or -1 within the line of a size. After the
  /// bytes of a chunk comes the end of a line.
  var _left = -1;

  /// The size in the current line, how many digits it has, and whether only
  /// extensions can follow.
  var _size = 0;
  var _digits = 0;
  var _isSizeOver = false;

  // After the last chunk come fields that nobody asked for, and an empty line.
  var _isLast = false;
  var _trailer = 0;

  @override
  bool _isOver = false;

  @override
  void _read(_HttpConnection connection) {
    if (_left > 0) {
      final part = connection._next(_left);
      _left -= part.length;
      _give(part);
      return;
    }
    final data = connection._data;
    var at = connection._at;
    while (at < data.length && _left <= 0 && !_isOver) {
      _isLast ? _readTrailer(data[at++]) : _readSize(data[at++]);
    }
    connection._advance(at);
  }

  void _readTrailer(int unit) {
    if (unit == 0x0d) return;
    if (unit != 0x0a) {
      if (++_trailer > _HttpConnection._mostHead) throw _failure;
      return;
    }
    _isOver = _trailer == 0;
    _trailer = 0;
  }

  void _readSize(int unit) {
    if (unit == 0x0d) {
      _isSizeOver = true;
      return;
    }
    if (unit == 0x0a) {
      // The line end after the bytes of a chunk is not a size.
      if (_left == 0) {
        _left = -1;
        _isSizeOver = false;
        return;
      }
      if (_digits == 0) throw _failure;
      _isLast = _size == 0;
      _left = _size;
      _size = _digits = 0;
      _isSizeOver = false;
      return;
    }
    if (_left == 0) throw _failure;
    if (_isSizeOver) return;
    final digit = switch (unit) {
      >= 0x30 && <= 0x39 => unit - 0x30,
      >= 0x41 && <= 0x46 => unit - 0x37,
      >= 0x61 && <= 0x66 => unit - 0x57,
      0x3b || 0x20 || 9 => -1,
      _ => throw _failure,
    };
    if (digit < 0) {
      _isSizeOver = true;
      return;
    }
    if (++_digits > 15) throw _failure;
    _size = _size << 4 | digit;
  }

  static const _failure = HttpException('Invalid chunk');
}

/// A socket that belonged to HTTP before.
final class _DetachedSocket(
  final Socket _socket,
  final StreamSubscription<Uint8List> _input,
  Uint8List rest,
) extends Stream<Uint8List> implements Socket {
  this {
    _input
      ..onData(_bytes.add)
      ..onError(_bytes.addError)
      ..onDone(_bytes.close);
    if (!_input.isPaused) _input.pause();
    if (rest.isNotEmpty) _bytes.add(rest);
  }

  late final _bytes = StreamController<Uint8List>(
    onListen: _input.resume,
    onPause: _input.pause,
    onResume: _input.resume,
    onCancel: _input.cancel,
    sync: true,
  );

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _bytes.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding encoding) => _socket.encoding = encoding;
  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void addError(error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);
  @override
  Future addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  Future flush() => _socket.flush();
  @override
  Future close() => _socket.close();
  @override
  Future get done => _socket.done;
  @override
  void destroy() => _socket.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
}

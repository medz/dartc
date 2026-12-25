part of 'io.dart';

/// The bytes of a raw socket as a stream and a sink.
base class _Socket._(final RawSocket _raw, final _SocketWriter _writer)
    extends _IOSink
    with Stream<Uint8List>
    implements Socket {
  new(RawSocket raw) : this._(raw, _SocketWriter(raw));

  this : super(_writer, utf8) {
    _raw
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
    _subscription = _raw.listen(_handle, onError: _failed, onDone: _ended);
  }

  late final _bytes = StreamController<Uint8List>(
    onListen: _resume,
    onPause: () {
      if (!_isOver) _raw.readEventsEnabled = false;
    },
    onResume: _resume,
    onCancel: () {
      if (!_isOver) _raw.shutdown(.receive);
    },
    sync: true,
  );

  late final StreamSubscription<RawSocketEvent> _subscription;

  /// Whether the socket was destroyed or belongs to somebody else.
  var _isOver = false;

  void _resume() {
    if (!_isOver) _raw.readEventsEnabled = true;
  }

  void _handle(RawSocketEvent event) {
    switch (event) {
      case .read:
        if (_raw.read() case final bytes?) _bytes.add(bytes);
      case .write:
        _writer._continue();
      case .readClosed:
        _bytes.close();
      case .closed:
        break;
    }
  }

  void _failed(Object error, StackTrace trace) {
    if (_bytes.hasListener) _bytes.addError(error, trace);
    _writer._fail(error, trace);
  }

  void _ended() {
    _isOver = true;
    if (!_bytes.isClosed) _bytes.close();
    _writer._fail(const SocketException.closed(), StackTrace.current);
  }

  /// Gives the raw socket and its events to somebody else, for whom this one
  /// is destroyed.
  (RawSocket, StreamSubscription<RawSocketEvent>) _detach() {
    _checkOpen();
    _isOver = _isClosed = true;
    _bytes.close();
    if (!_done.isCompleted) _done.complete();
    return (_raw, _subscription);
  }

  void _checkOpen() {
    if (_isOver) throw const SocketException.closed();
  }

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
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('A socket cannot send errors');

  @override
  void destroy() {
    if (_isOver) return;
    _isOver = true;
    _writer._stop();
    _raw.close();
    if (!_bytes.isClosed) _bytes.close();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  bool setOption(SocketOption option, bool enabled) {
    _checkOpen();
    return _raw.setOption(option, enabled);
  }

  @override
  Uint8List getRawOption(RawSocketOption option) {
    _checkOpen();
    return _raw.getRawOption(option);
  }

  @override
  void setRawOption(RawSocketOption option) {
    _checkOpen();
    _raw.setRawOption(option);
  }

  @override
  int get port => _raw.port;
  @override
  int get remotePort => _raw.remotePort;
  @override
  InternetAddress get address => _raw.address;
  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;
}

/// Writes streams to a raw socket, and lets them wait while it takes nothing.
final class _SocketWriter(final RawSocket _raw)
    implements StreamConsumer<List<int>> {
  StreamSubscription<List<int>>? _source;
  late Completer<void> _added;

  // What is left to write.
  List<int> _data = const [];
  var _at = 0;

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final added = _added = Completer();
    _source = stream.listen(
      _write,
      onError: _fail,
      onDone: () {
        _source = null;
        added.complete();
      },
    );
    return added.future;
  }

  void _write(List<int> data) {
    _data = data;
    _at = 0;
    if (_put()) return;
    _source?.pause();
    _raw.writeEventsEnabled = true;
  }

  /// Writes what the socket takes now. Gives whether nothing is left.
  bool _put() {
    if (_at < _data.length) _at += _raw.write(_data, _at);
    if (_at < _data.length) return false;
    _data = const [];
    return true;
  }

  void _continue() {
    if (_source == null) return;
    if (_put()) {
      _source!.resume();
    } else {
      _raw.writeEventsEnabled = true;
    }
  }

  /// Ends the current stream with an error, if there is one.
  void _fail(Object error, StackTrace trace) {
    final source = _source;
    if (source == null) return;
    _source = null;
    source.cancel().ignore();
    _added.completeError(error, trace);
  }

  /// Ends the current stream as if all was written.
  void _stop() {
    final source = _source;
    if (source == null) return;
    _source = null;
    source.cancel().ignore();
    _added.complete();
  }

  @override
  Future<void> close() async => _raw.shutdown(.send);
}

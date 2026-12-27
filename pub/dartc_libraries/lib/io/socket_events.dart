part of 'io.dart';

/// The events of a socket for one listener.
abstract base class _SocketEvents() extends Stream<RawSocketEvent> {
  late final _events = StreamController<RawSocketEvent>(
    onListen: _update,
    onPause: _update,
    onResume: _update,
    onCancel: _update,
    sync: true,
  );

  var _wantsReads = true;
  var _wantsWrites = true;

  /// Whether the listener was told that there is something to read and did not
  /// read yet. Telling it again would keep the program busy.
  var _isTold = false;

  var _isReadOver = false;
  var _isWriteOver = false;
  var _isClosed = false;

  bool get readEventsEnabled => _wantsReads;
  set readEventsEnabled(bool value) {
    _wantsReads = value;
    _isTold = false;
    _update();
  }

  bool get writeEventsEnabled => _wantsWrites;
  set writeEventsEnabled(bool value) {
    _wantsWrites = value;
    _update();
  }

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  bool get _listens => !_isClosed && _events.hasListener && !_events.isPaused;

  /// Whether the listener is to be told about something to read.
  bool get _awaitsRead => _listens && _wantsReads && !_isTold && !_isReadOver;
  bool get _awaitsWrite => _listens && _wantsWrites;

  /// Waits for what the listener wants from now on.
  void _update();

  void _onReadable() {
    _isTold = true;
    _events.add(RawSocketEvent.read);
    _update();
  }

  void _onWritable() {
    _wantsWrites = false;
    _events.add(RawSocketEvent.write);
    _update();
  }

  void _wasRead() {
    if (!_isTold) return;
    _isTold = false;
    _update();
  }

  /// The other side sends no more.
  void _endReads() {
    _isReadOver = true;
    _events.add(RawSocketEvent.readClosed);
    _isWriteOver ? _end() : _update();
  }

  /// Closes the socket. The stream then ends, after [error] if there is one.
  void _end([Object? error]) {
    if (_isClosed) return;
    _isClosed = true;
    _release();
    // Not from within the call that closes it.
    scheduleMicrotask(() {
      if (error != null) _events.addError(error);
      _events
        ..add(RawSocketEvent.closed)
        ..close();
    });
  }

  /// Gives back what belongs to the socket.
  void _release();
}

/// The end of what a write takes of [buffer].
int _checkPart(List<int> buffer, int offset, int? count) {
  final end = offset + (count ?? buffer.length - offset);
  return RangeError.checkValidRange(offset, end, buffer.length);
}

const _noMessages = 'The sockets of Windows have no messages';

/// A socket of the system.
abstract base class _EventSocket(int file) extends _SocketEvents {
  this {
    _watcher = _SocketWatcher(file, this);
  }

  late final _SocketWatcher _watcher;

  int get _file => _watcher.file;

  @override
  void _update() =>
      _watcher.watch(forReading: _awaitsRead, forWriting: _awaitsWrite);

  @override
  void _release() => _watcher.close();

  /// Tells the listener what there is to read already. False if nothing is.
  bool _look() => false;

  SocketException _socketFailure(int code, String message) => SocketException(
    message,
    osError: _osError(code),
    address: localAddress(_file) == null ? null : address,
    port: port,
  );

  SocketAddress get _local {
    if (_isClosed) throw const SocketException.closed();
    return localAddress(_file)!;
  }

  InternetAddress get address => _Address(_local);
  int get port => _local.port;

  Uint8List getRawOption(RawSocketOption option) {
    final length = option.value.length;
    final value = Bytes(length)..copy(0, bytesOf(option.value), 0, length);
    final result = getSocketOption(_file, option.level, option.option, value);
    if (result < 0) throw _osError(-result);
    option.value.setAll(0, _listOf(value, length));
    return option.value;
  }

  void setRawOption(RawSocketOption option) {
    final result = setSocketOption(
      _file,
      option.level,
      option.option,
      bytesOf(option.value),
      0,
      option.value.length,
    );
    if (result < 0) throw _osError(-result);
  }
}

final class _SocketWatcher(super.file, final _EventSocket _socket)
    extends Watcher {
  @override
  bool look() => _socket._look();

  @override
  void onReadable() => _socket._onReadable();

  @override
  void onWritable() => _socket._onWritable();
}

final class _RawSocket(
  super.file, [

  /// The address that was connected to, with the name that was looked up.
  final InternetAddress? _remote,
]) extends _EventSocket implements RawSocket {
  @override
  void _onReadable() {
    // To ask takes a call of the system, which most messages do without.
    _watcher.isMaybeOver ? _look() : super._onReadable();
  }

  @override
  bool _look() {
    if (!_awaitsRead) return false;
    final found = peekSocket(_file);
    if (found == -ErrorCode.again) return false;
    if (found > 0) {
      super._onReadable();
    } else if (found == 0) {
      _endReads();
    } else {
      _end(_socketFailure(-found, 'Cannot read socket'));
    }
    return true;
  }

  @override
  int available() => _isClosed ? 0 : availableBytes(_file);

  /// How many bytes a read gives that asks for no number.
  var _usual = _blockSize;

  @override
  Uint8List? read([int? len]) {
    if (len != null && len < 0) throw ArgumentError.value(len, 'len');
    if (_isClosed || _isReadOver || len == 0) return null;
    // The end and errors follow as events.
    final (bytes, result) = _readBlock(_file, len ?? _usual);
    _wasRead();
    return result <= 0 ? null : bytes;
  }

  @override
  SocketMessage? readMessage([int? count]) {
    if (system.isWindows) throw UnsupportedError(_noMessages);
    if (count != null && count < 0) throw ArgumentError.value(count, 'count');
    if (_isClosed || _isReadOver || count == 0) return null;
    final (length, bytes, controls) = receiveMessage(
      _file,
      count ?? max(1, available()),
    );
    _wasRead();
    if (length < 0 || length == 0 && controls.isEmpty) return null;
    return SocketMessage(listOf(bytes, length) as Uint8List, [
      for (final control in controls) _ControlMessage(control),
    ]);
  }

  @override
  int write(List<int> buffer, [int offset = 0, int? count]) {
    final end = _checkPart(buffer, offset, count);
    if (_isClosed || _isWriteOver || end == offset) return 0;
    final bytes = bytesOf(_bytesFrom(buffer, offset, end));
    return _written(writeSocket(_file, bytes, 0, end - offset));
  }

  int _written(int result) {
    if (result >= 0) return result;
    if (result != -ErrorCode.again) {
      _end(_socketFailure(-result, 'Cannot write to socket'));
    }
    return 0;
  }

  @override
  int sendMessage(
    List<SocketControlMessage> controlMessages,
    List<int> data, [
    int offset = 0,
    int? count,
  ]) {
    if (system.isWindows) throw UnsupportedError(_noMessages);
    final end = _checkPart(data, offset, count);
    if (end == offset) throw ArgumentError.value(count, 'count', 'No bytes');
    if (_isClosed || _isWriteOver) return 0;
    final bytes = bytesOf(_bytesFrom(data, offset, end));
    final result = system.sendMessage(
      _file,
      [
        for (final message in controlMessages)
          (message as _ControlMessage)._message,
      ],
      bytes,
      0,
      end - offset,
    );
    if (result >= 0) return result;
    if (result == -ErrorCode.again) return 0;
    throw _osError(-result);
  }

  SocketAddress get _other {
    if (_isClosed) throw const SocketException.closed();
    final other = system.remoteAddress(_file);
    if (other != null) return other;
    throw const SocketException('The other side is gone');
  }

  @override
  int get remotePort => _other.port;

  @override
  InternetAddress get remoteAddress => _isClosed
      ? throw const SocketException.closed()
      : _remote ?? _Address(_other);

  @override
  Future<RawSocket> close() async {
    _end();
    return this;
  }

  @override
  void shutdown(SocketDirection direction) {
    if (_isClosed) return;
    if (direction == .both) return _end();
    final isSend = direction == .send;
    // The other side has ended it already.
    if (!isSend && _isReadOver) return;
    shutdownSocket(_file, reads: !isSend, writes: isSend);
    if (!isSend) return;
    _isWriteOver = true;
    if (_isReadOver) _end();
  }

  @override
  bool setOption(SocketOption option, bool enabled) =>
      !_isClosed &&
      setSocketNumber(
            _file,
            SocketLevel.tcp,
            SocketOptionCode.noDelay,
            enabled ? 1 : 0,
          ) >=
          0;
}

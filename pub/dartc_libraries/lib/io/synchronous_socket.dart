part of 'io.dart';

/// A connection on which every operation waits.
abstract interface class RawSynchronousSocket() {
  /// Connects to [host], a name or an [InternetAddress].
  static RawSynchronousSocket connectSync(dynamic host, int port) {
    _checkPort(port);
    final addresses = switch (host) {
      final InternetAddress address => [address],
      final String name => _lookUp(name),
      _ => throw ArgumentError.value(host, 'host'),
    };
    SocketException? failure;
    for (final address in addresses) {
      final target = (address as _Address)._at(port);
      final file = openSocket(target.family, .stream);
      var result = file < 0 ? file : connectSocket(file, target);
      if (result == -ErrorCode.inProgress) {
        waitForFile(file, forWriting: true);
        result = -takeSocketError(file);
      }
      if (result >= 0) return _RawSynchronousSocket(file);
      if (file >= 0) closeFile(file);
      failure ??= SocketException(
        'Cannot connect',
        osError: _osError(-result),
        address: address,
        port: port,
      );
    }
    throw failure!;
  }

  static List<InternetAddress> _lookUp(String name) {
    final lookup = _Lookup(name, .any);
    for (final query in lookup.queries) {
      query.run();
    }
    return lookup.result;
  }

  /// How many bytes can be read without a wait.
  int available();
  void closeSync();

  /// Reads to [buffer] from [start] to [end] and gives the number of bytes.
  int readIntoSync(List<int> buffer, [int start = 0, int? end]);

  /// Waits for up to [bytes] bytes. Gives null at the end.
  List<int>? readSync(int bytes);
  void shutdown(SocketDirection direction);
  void writeFromSync(List<int> buffer, [int start = 0, int? end]);

  int get port;
  int get remotePort;
  InternetAddress get address;
  InternetAddress get remoteAddress;
}

@pragma('vm:isolate-unsendable')
final class _RawSynchronousSocket(final int _file)
    implements RawSynchronousSocket {
  var _isClosed = false;
  var _isReadOver = false;
  var _isWriteOver = false;

  int get _open => _isClosed ? throw const SocketException.closed() : _file;

  static int _checkedSocket(int result) => result < 0
      ? throw SocketException(
          'The connection failed',
          osError: _osError(-result),
        )
      : result;

  @override
  int available() => availableBytes(_open);

  @override
  void closeSync() {
    if (_isClosed) return;
    _isClosed = true;
    closeFile(_file);
  }

  /// The next bytes, or an empty list at the end.
  Uint8List _read(int most) {
    final file = _open;
    if (_isReadOver) return Uint8List(0);
    while (true) {
      final (bytes, result) = _readBlock(file, most);
      if (result != -ErrorCode.again) {
        _checkedSocket(result);
        return bytes;
      }
      waitForFile(file, forWriting: false);
    }
  }

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) {
    final stop = RangeError.checkValidRange(start, end, buffer.length);
    if (start == stop) return 0;
    final bytes = _read(stop - start);
    buffer.setAll(start, bytes);
    return bytes.length;
  }

  @override
  List<int>? readSync(int bytes) {
    RangeError.checkNotNegative(bytes, 'bytes');
    if (bytes == 0) return Uint8List(0);
    final result = _read(bytes);
    return result.isEmpty ? null : result;
  }

  @override
  void shutdown(SocketDirection direction) {
    if (_isClosed) return;
    _isReadOver |= direction != .send;
    _isWriteOver |= direction != .receive;
    if (_isReadOver && _isWriteOver) return closeSync();
    shutdownSocket(_file, reads: _isReadOver, writes: _isWriteOver);
  }

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    final stop = RangeError.checkValidRange(start, end, buffer.length);
    final file = _open;
    if (_isWriteOver) throw const SocketException.closed();
    final (bytes, at) = _memoryOf(_bytesFrom(buffer, start, stop));
    for (var done = 0; done < stop - start;) {
      final result = writeSocket(file, bytes, at + done, stop - start - done);
      if (result == -ErrorCode.again) {
        waitForFile(file, forWriting: true);
      } else {
        done += _checkedSocket(result);
      }
    }
  }

  @override
  int get port => localAddress(_open)!.port;
  @override
  InternetAddress get address => _Address(localAddress(_open)!);

  SocketAddress get _other =>
      system.remoteAddress(_open) ??
      (throw const SocketException('The other side is gone'));

  @override
  int get remotePort => _other.port;
  @override
  InternetAddress get remoteAddress => _Address(_other);
}

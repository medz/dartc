part of 'io.dart';

/// How much one read gives, unless somebody asks for another number of bytes.
const _blockSize = 65536;

/// The most that one read gives. Four of the longest records of TLS fit.
const _mostRead = _blockSize + 256;

/// Where reads put their bytes. A list of its own size gets few of them, and
/// many keep the block.
var _block = Bytes.unset(_mostRead);

/// Reads up to [most] bytes of what [file] has now. Gives an error code if it
/// has none or fails, and no bytes at the end.
(Uint8List, int) _readBlock(int file, [int most = _blockSize]) {
  final length = readFile(file, _block, 0, min(most, _mostRead));
  if (length <= _blockSize ~/ 2) {
    return (_listOf(_block, max(0, length)), length);
  }
  _block.fill(length, _mostRead, 0);
  final bytes = listOf(_block, length) as Uint8List;
  _block = Bytes.unset(_mostRead);
  return (bytes, length);
}

/// A list of the first [length] bytes of [bytes].
Uint8List _listOf(Bytes bytes, int length) =>
    listOf(Bytes.unset(length)..copy(0, bytes, 0, length), length) as Uint8List;

/// What is left of [file], but no more than [most] bytes if that is not null.
/// Closes the file at the end.
Stream<List<int>> _inputOf(int file, String path, [int? most]) {
  if (FileStatus.ofFile(file)?.kind == .file) {
    return _fileInput(file, path, most);
  }
  final input = _inputFrom(file, path, closes: true).stream;
  return most == null ? input : _limited(input, most);
}

/// The files of a file system are always ready, so that the wait is for the
/// other events alone.
Stream<List<int>> _fileInput(int file, String path, int? most) async* {
  try {
    var left = most ?? _blockSize;
    while (left > 0) {
      final (bytes, result) = await _later(
        () => _readBlock(file, left < _blockSize ? left : _blockSize),
      );
      _checked(result, 'Cannot read file', path);
      if (result == 0) return;
      yield bytes;
      if (most != null) left -= result;
    }
  } finally {
    closeFile(file);
  }
}

Stream<List<int>> _limited(Stream<List<int>> input, int most) async* {
  var left = most;
  if (left == 0) return;
  await for (final bytes in input) {
    if (bytes.length >= left) {
      yield _bytesFrom(bytes, 0, left);
      return;
    }
    yield bytes;
    left -= bytes.length;
  }
}

/// Reads a pipe, terminal or other device whenever it has something.
final class _Input(
  super.file,
  final String _path, [

  /// Whether the end of the stream closes the file. Others may still use the
  /// standard input.
  final bool _closes = true,
]) extends Watcher {
  late final _controller = StreamController<List<int>>(
    onListen: _resume,
    onPause: _pause,
    onResume: _resume,
    onCancel: _end,
    sync: true,
  );

  Stream<List<int>> get stream => _controller.stream;

  var _isOver = false;

  void _resume() {
    if (!_isOver) watch(forReading: true, forWriting: false);
  }

  void _pause() => watch(forReading: false, forWriting: false);

  void _end() {
    if (_isOver) return;
    _isOver = true;
    _closes ? close() : unwatch();
  }

  @override
  void onReadable() {
    final (bytes, result) = _readBlock(file);
    if (result == -ErrorCode.again) return;
    if (result > 0) return _controller.add(bytes);
    _end();
    if (result < 0) {
      _controller.addError(_failure(-result, 'Cannot read file', _path));
    }
    _controller.close();
  }

  @override
  void onWritable() {}
}

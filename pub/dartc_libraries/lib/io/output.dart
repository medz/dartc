part of 'io.dart';

/// Writes a file, pipe or terminal once it is open.
final class _Output(final Future<int> Function() _open, final String _path)
    implements StreamConsumer<List<int>> {
  late final Future<_Writer> _writer = _open().then(
    (file) => system.isDarwin && _path.isNotEmpty && _canWaitFor(file)
        ? _PipeWriter(file, _path)
        : _Writer(file, _path),
  );

  @override
  Future<void> addStream(Stream<List<int>> stream) {
    final added = Completer<void>();
    // What the stream gives before the file is open waits in it.
    final subscription = stream.listen(null)..pause();
    _writer.then(
      (writer) {
        writer._take(subscription, added);
        subscription.resume();
      },
      onError: (Object error, StackTrace trace) {
        subscription.cancel().ignore();
        added.completeError(error, trace);
      },
    );
    return added.future;
  }

  @override
  Future<void> close() async {
    final file = (await _writer).file;
    _checked(closeFile(file), 'Cannot close file', _path);
  }
}

/// Writes what a stream gives, and lets the stream wait while the file cannot
/// take more.
final class _Writer(super.file, final String _path) extends Watcher {
  StreamSubscription<List<int>>? _source;
  Completer<void>? _added;

  // What is left to write.
  late Bytes _bytes;
  var _at = 0;
  var _end = 0;

  /// Takes the events of [source] until it ends, and then completes [added].
  void _take(StreamSubscription<List<int>> source, Completer<void> added) {
    _source = source;
    _added = added;
    source
      ..onData(_write)
      ..onError((Object error, StackTrace trace) => _fail(error, trace))
      ..onDone(() {
        _source = null;
        added.complete();
      });
  }

  void _fail(Object error, StackTrace trace) {
    unwatch();
    _source!.cancel().ignore();
    _source = null;
    _added!.completeError(error, trace);
  }

  void _write(List<int> data) {
    final bytes = _bytesFrom(data, 0, data.length);
    _bytes = bytesOf(bytes);
    _at = 0;
    _end = bytes.length;
    if (_continue()) return;
    _source!.pause();
    watch(forReading: false, forWriting: true);
  }

  /// Writes what the file takes now. Gives whether nothing is left to do.
  bool _continue() {
    while (_at < _end) {
      final result = _put(_end - _at);
      if (result == -ErrorCode.again) return false;
      if (result < 0) {
        _fail(
          _failure(-result, 'Cannot write file', _path),
          StackTrace.current,
        );
        return true;
      }
      _at += result;
    }
    return true;
  }

  int _put(int count) => writeFile(file, _bytes, _at, count);

  @override
  void onReadable() {}

  @override
  void onWritable() {
    if (!_continue() || _source == null) return;
    watch(forReading: false, forWriting: false);
    _source!.resume();
  }
}

/// Writes a file whose descriptor other programs share, so that a write waits.
/// None is larger than what a pipe that is ready takes at once.
final class _SharedWriter(super.file, super._path) extends _Writer {
  static const _most = 512;

  /// Whether the file takes something without a wait.
  var _isReady = false;

  @override
  int _put(int count) {
    if (!_isReady) return -ErrorCode.again;
    _isReady = false;
    return super._put(count < _most ? count : _most);
  }

  @override
  void onWritable() {
    _isReady = true;
    super.onWritable();
  }
}

part of 'io.dart';

/// The most that one event reads or writes of a file, so that others do not
/// wait for long.
const _pieceSize = 1 << 20;

/// Whether [file] is a pipe, terminal or other device, which can have nothing
/// to read yet and no room to write. On Windows the system calls wait for them.
bool _canWaitFor(int file) =>
    !system.isWindows && FileStatus.ofFile(file)?.kind != .file;

/// Lets the reader of [file] leave without the end of the program, which then
/// gets an error. On Linux each program that can tell of errors starts so.
void _letReadersLeave(int file) {
  if (system.isDarwin && _canWaitFor(file)) ignoreBrokenPipes();
}

/// Whether [file] needs a [_NamedPipe]. Only macOS has any, and what comes after
/// a look at the system stays out of the programs of others.
bool _isNamedPipe(int file) => FileStatus.ofFile(file)?.isNamedPipe ?? false;

_Input _inputFrom(int file, String path, {required bool closes}) =>
    system.isDarwin && _isNamedPipe(file)
    ? _PipeInput(file, path, closes)
    : _Input(file, path, closes);

/// What waits for a pipe with a name on macOS, whose queue of events does not
/// tell that the other side was closed. A look from time to time does.
base mixin _NamedPipe on Watcher {
  _Look? _look;

  @override
  void watch({required bool forReading, required bool forWriting}) {
    super.watch(forReading: forReading, forWriting: forWriting);
    _look?.cancel();
    if (!forReading && !forWriting) return;
    (_look ??= _Look(this)).start(forWriting: forWriting);
  }

  @override
  void unwatch() {
    super.unwatch();
    _look?.cancel();
  }

  @override
  void close() {
    super.close();
    _look?.cancel();
  }
}

final class _PipeInput(super.file, super._path, super._closes)
    extends _Input
    with _NamedPipe;

final class _PipeWriter(super.file, super._path)
    extends _Writer
    with _NamedPipe;

final class _Look(final Watcher _watcher) extends Alarm {
  static const _pause = 16000000;
  var _forWriting = false;

  void start({required bool forWriting}) {
    _forWriting = forWriting;
    set(monotonicNanoseconds() + _pause);
  }

  @override
  void ring() {
    // The watcher may end its wait.
    set(monotonicNanoseconds() + _pause);
    if (!isFileReady(_watcher.file, forWriting: _forWriting)) return;
    _forWriting ? _watcher.onWritable() : _watcher.onReadable();
  }
}

/// An operation on files in steps, each in an event of its own, so that others
/// come between them.
abstract base class _Steps<T>() extends Alarm {
  final _done = Completer<T>();

  /// Where an [Encoding] of the program runs and errors are told.
  final _zone = Zone.current;

  /// Nanoseconds until the next step.
  var _wait = 0;

  /// Where the rest of what [_flush] does begins and ends.
  (int, int)? _toFlush;

  Future<T> start() {
    set(monotonicNanoseconds());
    return _done.future;
  }

  /// Does what needs no wait. Gives the outcome, or null if more is to do.
  T? step();

  /// Gives back what this holds, after the last step.
  void end();

  @override
  void ring() => _zone.run(_advance);

  void _advance() {
    final T? result;
    try {
      result = step();
    } catch (error, trace) {
      end();
      return _done.completeError(error, trace);
    }
    if (result == null) return set(monotonicNanoseconds() + _wait);
    end();
    _done.complete(result);
  }

  /// Looks again after a while, which grows as long as nothing happens. Few
  /// programs use pipes in this way, and the event loop would have to know
  /// their files in each program that reads a file.
  Null _pause() {
    const shortest = 1000000;
    const longest = 16000000;
    _wait = _wait == 0 ? shortest : min(2 * _wait, longest);
  }

  /// Reads up to [_pieceSize] bytes to [contents], and no more than [most] in
  /// all. Gives whether these are there or the file ends. Of what [canWait] it
  /// takes what comes first, unless it [readsAll].
  bool _read(
    FileContents contents,
    int most,
    String path, {
    required bool canWait,
    required bool readsAll,
  }) {
    final end = contents.length + _pieceSize;
    while (contents.length < end) {
      final wanted = min(end, most) - contents.length;
      if (wanted == 0) return true;
      if (canWait && _mustWait(contents.file, contents.bytes)) {
        _pause();
        return false;
      }
      final hasMore = contents.readMore(wanted);
      if (contents.isEmpty) {
        _pause();
        return false;
      }
      _wait = 0;
      if (!hasMore) {
        _checked(contents.result.$2, 'Cannot read file', path);
        return true;
      }
      if (canWait && !readsAll) return true;
    }
    return false;
  }

  /// Whether a read of [file] would find nothing yet. One of no bytes tells at
  /// once if [file] is not open for it.
  static bool _mustWait(int file, Bytes bytes) =>
      !isFileReady(file, forWriting: false) && readFile(file, bytes, 0, 0) == 0;

  /// Writes from [at] in [bytes] on, up to [end], what one event can. Gives
  /// where the rest begins.
  int _write(
    int file,
    Bytes bytes,
    int at,
    int end,
    String path, {
    required bool canWait,
  }) {
    if (at == end) return at;
    // A pipe that is ready has room for so much, whether its writes wait or not.
    final most = canWait ? _SharedWriter._most : _pieceSize;
    final mustWait =
        canWait &&
        !isFileReady(file, forWriting: true) &&
        writeFile(file, bytes, 0, 0) == 0;
    final count = mustWait
        ? -ErrorCode.again
        : writeFile(file, bytes, at, min(end - at, most));
    if (count == -ErrorCode.again) {
      _pause();
      return at;
    }
    _wait = 0;
    return at + _checked(count, 'Cannot write file', path);
  }

  /// Brings to the device what one event can of [file]. Gives whether all is
  /// there.
  bool _flush(int file, String path) {
    const message = 'Cannot flush file';
    // Smaller ones take longer in all: 2 MB at a time a fifth more.
    const piece = 8 * _pieceSize;
    const longest = 1000000;
    if (!system.isDarwin && !system.isWindows) {
      final (at, end) = _toFlush ?? (0, FileStatus.ofFile(file)!.size);
      final start = monotonicNanoseconds();
      // What is there already takes no time, so that one event passes it all.
      for (var next = at; next < end && end > piece;) {
        _checked(synchronizePart(file, next, piece), message, path);
        next += piece;
        if (monotonicNanoseconds() - start > longest) {
          _toFlush = (next, end);
          return false;
        }
      }
    }
    _checked(synchronizeFile(file), message, path);
    return true;
  }
}

Uint8List _listIn(FileContents contents) =>
    listOf(contents.bytes, contents.length) as Uint8List;

/// Reads a whole file.
abstract base class _WholeReading<T>(final _File _source) extends _Steps<T> {
  FileContents? _contents;
  var _canWait = false;

  T _convert(Uint8List bytes);

  @override
  T? step() {
    var contents = _contents;
    if (contents == null) {
      final file = _source._open(
        OpenFlags.read | OpenFlags.nonBlocking,
        _File._cannotOpen,
      );
      final status = FileStatus.ofFile(file)!;
      _canWait = !system.isWindows && status.kind != .file;
      // One byte more finds the end without another block.
      contents = _contents = FileContents(file, status.size + 1);
    }
    return _read(
          contents,
          1 << 62,
          _source.path,
          canWait: _canWait,
          readsAll: true,
        )
        ? _convert(_listIn(contents))
        : null;
  }

  @override
  void end() {
    if (_contents case final contents?) closeFile(contents.file);
  }
}

final class _BytesReading(super._source) extends _WholeReading<Uint8List> {
  @override
  Uint8List _convert(Uint8List bytes) => bytes;
}

final class _TextReading(super._source, final Encoding _encoding)
    extends _WholeReading<String> {
  @override
  String _convert(Uint8List bytes) => _source._decode(bytes, _encoding);
}

final class _LinesReading(super._source, final Encoding _encoding)
    extends _WholeReading<List<String>> {
  @override
  List<String> _convert(Uint8List bytes) => _source._linesIn(bytes, _encoding);
}

/// Reads a part of a file that is open.
final class _PartReading(final _OpenFile _source, final int _count)
    extends _Steps<Uint8List> {
  final _contents = FileContents(_source._file, _count);

  @override
  Uint8List? step() =>
      _read(
        _contents,
        _count,
        _source.path,
        canWait: _source._canWait,
        readsAll: false,
      )
      ? _listIn(_contents)
      : null;

  @override
  void end() => _source._isPending = false;
}

/// Writes to a file that is open.
final class _PartWriting(final _OpenFile _target, final Uint8List _data)
    extends _Steps<RandomAccessFile> {
  var _at = 0;

  @override
  RandomAccessFile? step() {
    final end = _data.length;
    _at = _write(
      _target._file,
      bytesOf(_data),
      _at,
      end,
      _target.path,
      canWait: _target._canWait,
    );
    return _at == end ? _target : null;
  }

  @override
  void end() => _target._isPending = false;
}

/// Brings to the device what was written to a file that is open.
final class _Flushing(final _OpenFile _target)
    extends _Steps<RandomAccessFile> {
  @override
  RandomAccessFile? step() =>
      _flush(_target._file, _target.path) ? _target : null;

  @override
  void end() => _target._isPending = false;
}

/// Opens a file and gives what [_convert] makes of it. A pipe without a reader
/// is not open for writing before it has one.
final class _Opening<T>(
  final _File _file,
  final FileMode _mode,
  final T Function(int file) _convert,
) extends _Steps<T> {
  @override
  T? step() {
    final file = _file._openAtOnce(
      _mode._flags | _mode._creation,
      _File._cannotOpen,
      _File._forAll,
    );
    return file == null ? _pause() : _convert(_file._prepared(file, _mode));
  }

  @override
  void end() {}
}

/// Writes a whole file.
final class _WholeWriting(
  final _File _target,
  final Uint8List _data,
  final FileMode _mode, {
  required final bool _flushes,
}) extends _Steps<File> {
  int? _file;
  var _canWait = false;
  var _at = 0;

  @override
  File? step() {
    var file = _file;
    if (file == null) {
      file = _target._openAtOnce(
        _mode._flags | _mode._creation,
        _File._cannotOpen,
        _File._forAll,
      );
      if (file == null) return _pause();
      _file = _target._prepared(file, _mode);
      _canWait = _canWaitFor(file);
    }
    final end = _data.length, path = _target.path;
    _at = _write(file, bytesOf(_data), _at, end, path, canWait: _canWait);
    if (_at < end) return null;
    if (_flushes && !_flush(file, path)) return null;
    _file = null;
    _checked(closeFile(file), 'Cannot close file', path);
    return _target;
  }

  @override
  void end() {
    if (_file case final file?) closeFile(file);
  }
}

/// Copies a file.
final class _Copying(final _File _source, final _File _target)
    extends _Steps<File> {
  static const _message = 'Cannot copy file';

  int? _from;
  int? _to;
  late FileStatus _status;
  late bool _isTargetFile;

  // What is read and not yet written.
  FileContents? _block;
  var _at = 0;

  @override
  File? step() {
    final from = _from ??= _openSource();
    var to = _to;
    if (to == null) {
      to = _to = _target._openAtOnce(
        OpenFlags.write | OpenFlags.create,
        _message,
        _status.mode & _File._allRights,
      );
      if (to == null) return _pause();
      final old = FileStatus.ofFile(to)!;
      if (old.isSame(_status)) return _target;
      _isTargetFile = system.isWindows || old.kind == .file;
      _letReadersLeave(to);
      if (_isTargetFile) {
        final isSmall = _status.kind == .file && _status.size <= _pieceSize;
        final result = isSmall ? copyContents(from, to) : truncateFile(to, 0);
        _checked(result, _message, _target.path);
        if (isSmall) return _target;
      }
    }
    final block = _block ??= FileContents(from, _pieceSize);
    if (_at == block.length) {
      _at = 0;
      block.clear();
      final isRead = _read(
        block,
        _pieceSize,
        _source.path,
        canWait: _status.kind != .file,
        readsAll: false,
      );
      if (!isRead) return null;
      if (block.length == 0) return _target;
    }
    _at = _write(
      to,
      block.bytes,
      _at,
      block.length,
      _target.path,
      canWait: !_isTargetFile,
    );
    return null;
  }

  int _openSource() {
    final file = _source._open(
      OpenFlags.read | OpenFlags.nonBlocking,
      _message,
    );
    _status = FileStatus.ofFile(file)!;
    if (_status.kind == .directory) {
      closeFile(file);
      throw _failure(ErrorCode.isDirectory, _message, _source.path);
    }
    return file;
  }

  @override
  void end() {
    if (_from case final from?) closeFile(from);
    if (_to case final to?) closeFile(to);
  }
}

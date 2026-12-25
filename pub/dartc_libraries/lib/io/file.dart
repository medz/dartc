part of 'io.dart';

/// How a [File] is opened.
class const FileMode._(final int _flags, final bool _isAppended) {
  /// For reading alone.
  static const read = FileMode._(OpenFlags.read, false);

  /// For reading and writing. An existing file loses what it held.
  static const write = FileMode._(OpenFlags.readWrite, false);

  /// For reading and writing at the end of the file.
  static const append = FileMode._(OpenFlags.readWrite, true);

  /// For writing alone. An existing file loses what it held.
  static const writeOnly = FileMode._(OpenFlags.write, false);

  /// For writing alone, at the end of the file.
  static const writeOnlyAppend = FileMode._(OpenFlags.write, true);

  /// How to open a file that nobody is going to read. A pipe that is open for
  /// reading too would not wait for a reader, and lose what it holds.
  FileMode get _withoutReading => switch (this) {
    write => writeOnly,
    append => writeOnlyAppend,
    _ => this,
  };

  int get _creation => identical(this, read)
      ? 0
      : OpenFlags.create | (_isAppended ? 0 : OpenFlags.truncate);
}

/// How [RandomAccessFile.lock] locks a file.
class const FileLock._(final LockKind _kind, final bool _waits) {
  static const shared = FileLock._(.shared, false);
  static const exclusive = FileLock._(.exclusive, false);

  // These wait until others have unlocked the file.
  static const blockingShared = FileLock._(.shared, true);
  static const blockingExclusive = FileLock._(.exclusive, true);
}

/// A file with its path.
abstract interface class File implements FileSystemEntity {
  factory(String path) => switch (IOOverrides.current) {
    null => _File(path, toCString(path)),
    final overrides => overrides.createFile(path),
  };

  factory fromUri(Uri uri) => File(uri.toFilePath());

  factory fromRawPath(Uint8List rawPath) =>
      _File(_decoded(rawPath), _toCString(rawPath));

  /// Creates the file, and with [recursive] the directories that are to hold
  /// it. An existing file stays as it is, unless that is an error because of
  /// [exclusive].
  Future<File> create({bool recursive = false, bool exclusive = false});
  void createSync({bool recursive = false, bool exclusive = false});

  @override
  Future<File> rename(String newPath);
  @override
  File renameSync(String newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false});
  @override
  void deleteSync({bool recursive = false});

  /// Copies the file to [newPath], in place of a file there.
  Future<File> copy(String newPath);
  File copySync(String newPath);

  /// The size in bytes.
  Future<int> length();
  int lengthSync();

  @override
  File get absolute;

  Future<DateTime> lastAccessed();
  DateTime lastAccessedSync();
  Future setLastAccessed(DateTime time);
  void setLastAccessedSync(DateTime time);
  Future<DateTime> lastModified();
  DateTime lastModifiedSync();
  Future setLastModified(DateTime time);
  void setLastModifiedSync(DateTime time);

  Future<RandomAccessFile> open({FileMode mode = FileMode.read});
  RandomAccessFile openSync({FileMode mode = FileMode.read});

  /// The bytes from [start] to [end], or to the end of the file.
  Stream<List<int>> openRead([int? start, int? end]);

  /// A sink for the file, which must be closed.
  IOSink openWrite({FileMode mode = FileMode.write, Encoding encoding = utf8});

  Future<Uint8List> readAsBytes();
  Uint8List readAsBytesSync();
  Future<String> readAsString({Encoding encoding = utf8});
  String readAsStringSync({Encoding encoding = utf8});
  Future<List<String>> readAsLines({Encoding encoding = utf8});
  List<String> readAsLinesSync({Encoding encoding = utf8});

  /// Writes [bytes], which must stay as they are until then, and closes the
  /// file. With [flush], the device has them afterwards.
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  });
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  });
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  });
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  });

  @override
  String get path;
}

final class _File(super.path, super._name) extends _Entity implements File {
  static bool _isExpected(FileKind kind) => kind != .directory;

  // All may read and write, unless the process masks that.
  static const _forAll = 0x1b6;
  static const _allRights = 0x1ff;

  FileStatus get _known =>
      _status(followsLinks: true) ??
      (throw _failure(ErrorCode.noFile, 'Cannot get file status', path));

  @override
  bool existsSync() =>
      FileSystemEntityType._of(_status(followsLinks: true)) == .file;

  @override
  File get absolute => File(_absolutePath);

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      _later(() {
        createSync(recursive: recursive, exclusive: exclusive);
        return this;
      });

  @override
  void createSync({bool recursive = false, bool exclusive = false}) {
    if (recursive) parent.createSync(recursive: true);
    final flags =
        OpenFlags.write |
        OpenFlags.create |
        (exclusive ? OpenFlags.exclusive : 0);
    closeFile(
      _checked(openFile(_name, flags, _forAll), 'Cannot create file', path),
    );
  }

  @override
  Future<File> rename(String newPath) => _later(() => renameSync(newPath));

  @override
  File renameSync(String newPath) {
    _rename(newPath, _isExpected, ErrorCode.isDirectory);
    return File(newPath);
  }

  @override
  Future<File> delete({bool recursive = false}) => _later(() {
    deleteSync(recursive: recursive);
    return this;
  });

  @override
  void deleteSync({bool recursive = false}) =>
      _delete(recursive, _isExpected, ErrorCode.isDirectory);

  @override
  Future<File> copy(String newPath) =>
      _Copying(this, _File(newPath, toCString(newPath))).start();

  @override
  File copySync(String newPath) {
    const message = 'Cannot copy file';
    final source = _open(OpenFlags.read, message);
    try {
      final status = FileStatus.ofFile(source)!;
      if (status.kind == .directory) {
        throw _failure(ErrorCode.isDirectory, message, path);
      }
      final target = _checked(
        openFile(
          toCString(newPath),
          OpenFlags.write | OpenFlags.create,
          status.mode & _allRights,
        ),
        message,
        newPath,
      );
      // A file that is its own copy must not lose what it holds.
      if (!FileStatus.ofFile(target)!.isSame(status)) {
        final copied = copyContents(source, target);
        closeFile(target);
        _checked(copied, message, newPath);
      } else {
        closeFile(target);
      }
    } finally {
      closeFile(source);
    }
    return File(newPath);
  }

  @override
  Future<int> length() => _later(lengthSync);

  @override
  int lengthSync() => _known.size;

  @override
  Future<DateTime> lastAccessed() => _later(lastAccessedSync);

  @override
  DateTime lastAccessedSync() => .fromMicrosecondsSinceEpoch(_known.accessed);

  @override
  Future setLastAccessed(DateTime time) =>
      _later(() => setLastAccessedSync(time));

  @override
  void setLastAccessedSync(DateTime time) => _checked(
    setFileTimes(_name, time.microsecondsSinceEpoch, null),
    'Failed to set file access time',
    path,
  );

  @override
  Future<DateTime> lastModified() => _later(lastModifiedSync);

  @override
  DateTime lastModifiedSync() => .fromMicrosecondsSinceEpoch(_known.modified);

  @override
  Future setLastModified(DateTime time) =>
      _later(() => setLastModifiedSync(time));

  @override
  void setLastModifiedSync(DateTime time) => _checked(
    setFileTimes(_name, null, time.microsecondsSinceEpoch),
    'Failed to set file modification time',
    path,
  );

  int _open(int flags, String message) =>
      _checked(openFile(_name, flags, _forAll), message, path);

  /// Opens the file without a wait. Null for a pipe that has no reader yet.
  int? _openAtOnce(int flags, String message, int rights) {
    final file = openFile(_name, flags | OpenFlags.nonBlocking, rights);
    return file == -ErrorCode.noDevice &&
            _status(followsLinks: true)?.kind == .pipe
        ? null
        : _checked(file, message, path);
  }

  static const _cannotOpen = 'Cannot open file';

  /// Opens the file for [mode].
  int _openFor(FileMode mode) =>
      _prepared(_open(mode._flags | mode._creation, _cannotOpen), mode);

  /// [file] with the position where [mode] starts.
  int _prepared(int file, FileMode mode) {
    // What is no file of a file system has no end.
    if (mode._isAppended) seekFile(file, 0, .end);
    // The system refuses to write one.
    if (identical(mode, FileMode.read) &&
        FileStatus.ofFile(file)?.kind == .directory) {
      closeFile(file);
      throw _failure(ErrorCode.isDirectory, _cannotOpen, path);
    }
    return file;
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      _Opening<RandomAccessFile>(
        this,
        mode,
        (file) => _NonBlockingFile(path, file),
      ).start();

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) =>
      _OpenFile(path, _openFor(mode));

  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    if (start != null) RangeError.checkNotNegative(start, 'start');
    if (end != null) {
      RangeError.checkValueInInterval(end, start ?? 0, 1 << 62, 'end');
    }
    return _contents(start ?? 0, end);
  }

  Stream<List<int>> _contents(int start, int? end) async* {
    // A pipe opens at once and then waits for a writer.
    final file = await _later(
      () => _open(OpenFlags.read | OpenFlags.nonBlocking, _cannotOpen),
    );
    if (start > 0) {
      final result = seekFile(file, start, .start);
      if (result < 0) {
        closeFile(file);
        throw _failure(-result, 'Cannot read file', path);
      }
    }
    yield* _inputOf(file, path, end == null ? null : end - start);
  }

  @override
  IOSink openWrite({FileMode mode = FileMode.write, Encoding encoding = utf8}) {
    if (identical(mode, FileMode.read)) {
      throw ArgumentError.value(mode, 'mode', 'Does not write');
    }
    return IOSink(
      _Output(_Opening(this, mode._withoutReading, _writable).start, path),
      encoding: encoding,
    );
  }

  /// [file] once its reader can leave without the end of the program. On Linux
  /// that holds for each program that waits for files.
  static int _writable(int file) {
    if (system.isDarwin && _canWaitFor(file)) ignoreBrokenPipes();
    return file;
  }

  @override
  Future<Uint8List> readAsBytes() => _BytesReading(this).start();

  @override
  Uint8List readAsBytesSync() {
    final file = _open(OpenFlags.read, _cannotOpen);
    final (bytes, length) = readRest(file, FileStatus.ofFile(file)!.size);
    closeFile(file);
    _checked(length, 'Cannot read file', path);
    return listOf(bytes, length) as Uint8List;
  }

  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      _TextReading(this, encoding).start();

  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      _decode(readAsBytesSync(), encoding);

  String _decode(Uint8List bytes, Encoding encoding) {
    try {
      return encoding.decode(bytes);
    } on FormatException catch (error) {
      throw FileSystemException(
        "Failed to decode data using encoding '${encoding.name}': "
        '${error.message}',
        path,
      );
    }
  }

  @override
  Future<List<String>> readAsLines({Encoding encoding = utf8}) =>
      _LinesReading(this, encoding).start();

  @override
  List<String> readAsLinesSync({Encoding encoding = utf8}) =>
      _linesIn(readAsBytesSync(), encoding);

  List<String> _linesIn(Uint8List bytes, Encoding encoding) =>
      const LineSplitter().convert(_decode(bytes, encoding));

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _WholeWriting(
    this,
    _bytesFrom(bytes, 0, bytes.length),
    mode._withoutReading,
    flushes: flush,
  ).start();

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) {
    final file = openSync(mode: mode._withoutReading);
    try {
      file.writeFromSync(bytes);
      if (flush) file.flushSync();
    } finally {
      file.closeSync();
    }
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => writeAsBytes(encoding.encode(contents), mode: mode, flush: flush);

  @override
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => writeAsBytesSync(encoding.encode(contents), mode: mode, flush: flush);

  @override
  String toString() => "File: '$path'";
}

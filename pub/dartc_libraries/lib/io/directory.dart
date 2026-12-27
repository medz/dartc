part of 'io.dart';

/// A directory, which holds files, links and other directories.
abstract interface class Directory implements FileSystemEntity {
  factory(String path) => switch (IOOverrides.current) {
    null => _Directory(path, toCString(path)),
    final overrides => overrides.createDirectory(path),
  };

  factory fromRawPath(Uint8List path) =>
      _Directory(_decoded(path), _toCString(path));

  factory fromUri(Uri uri) => Directory(uri.toFilePath());

  /// The directory that relative paths start at.
  static Directory get current => switch (IOOverrides.current) {
    null => _Directory._current,
    final overrides => overrides.getCurrentDirectory(),
  };

  /// Takes a [Directory] or its path. Changes the directory for all isolates.
  static set current(dynamic path) {
    final wanted = switch (path) {
      final Directory directory => directory.path,
      final String path => path,
      _ => throw ArgumentError.value(path, 'path', 'No String or Directory'),
    };
    switch (IOOverrides.current) {
      case null:
        _Directory._current = wanted;
      case final overrides:
        overrides.setCurrentDirectory(wanted);
    }
  }

  /// Where temporary files go.
  static Directory get systemTemp => switch (IOOverrides.current) {
    null => _Directory._temporary,
    final overrides => overrides.getSystemTempDirectory(),
  };

  @override
  String get path;
  @override
  Uri get uri;

  /// Creates the directory if it does not exist, and with [recursive] those
  /// that are to hold it.
  Future<Directory> create({bool recursive = false});
  void createSync({bool recursive = false});

  /// Creates a directory in this one whose name starts with [prefix].
  Future<Directory> createTemp([String? prefix]);
  Directory createTempSync([String? prefix]);

  @override
  Future<String> resolveSymbolicLinks();
  @override
  String resolveSymbolicLinksSync();
  @override
  Future<Directory> rename(String newPath);
  @override
  Directory renameSync(String newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false});
  @override
  void deleteSync({bool recursive = false});
  @override
  Directory get absolute;

  /// What the directory holds, and with [recursive] what is in those
  /// directories. Links that work count as what they point to if [followLinks]
  /// is true.
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  });
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  });

  @override
  String toString();
}

String _decoded(Uint8List path) => utf8.decode(path, allowMalformed: true);

final class _Directory(super.path, super._name)
    extends _Entity
    implements Directory {
  static bool _isExpected(FileKind kind) => kind == .directory;

  static Directory get _current {
    final path = readCurrentDirectory();
    if (path == null) {
      throw _failure(ErrorCode.noFile, 'Getting current directory failed', '.');
    }
    return _Directory(path, toCString(path));
  }

  static set _current(String path) => _checked(
    changeDirectory(toCString(path)),
    'Setting current directory failed',
    path,
  );

  static Directory get _temporary {
    // Android gives an app the variable. A shell has this place.
    const mobile = '/data/local/tmp';
    final path =
        environment['TMPDIR'] ??
        (system.isWindows
            ? windowsTemporaryDirectory()
            : system.isMobile && !system.isDarwin
            ? mobile
            : '/tmp');
    return _Directory(path, toCString(path));
  }

  @override
  bool existsSync() => _status(followsLinks: true)?.kind == .directory;

  @override
  Directory get absolute => Directory(_absolutePath);

  @override
  Uri get uri => .directory(path);

  @override
  Future<Directory> create({bool recursive = false}) => _later(() {
    createSync(recursive: recursive);
    return this;
  });

  @override
  void createSync({bool recursive = false}) =>
      _checked(_make(recursive), 'Creation failed', path);

  int _make(bool recursive) {
    final result = makeDirectory(_name);
    if (result == -ErrorCode.exists && existsSync()) return 0;
    if (!recursive || result != -ErrorCode.noFile) return result;
    final above = FileSystemEntity.parentOf(path);
    if (above == path) return result;
    final made = _Directory(above, toCString(above))._make(true);
    if (made < 0) return made;
    final again = makeDirectory(_name);
    // `a/.` exists as soon as `a` does.
    return again == -ErrorCode.exists && existsSync() ? 0 : again;
  }

  @override
  Future<Directory> createTemp([String? prefix]) =>
      _later(() => createTempSync(prefix));

  @override
  Directory createTempSync([String? prefix]) {
    const letters = 'abcdefghijklmnopqrstuvwxyz0123456789';
    const onlyUser = 0x1c0;
    final random = Random.secure();
    final start = path.isEmpty ? path : _within(path, '');
    while (true) {
      final name = [
        for (var i = 0; i < 8; i++) letters[random.nextInt(letters.length)],
      ].join();
      final created = '$start${prefix ?? ''}$name';
      final result = makeDirectory(toCString(created), onlyUser);
      if (result == -ErrorCode.exists) continue;
      _checked(result, 'Creation of temporary directory failed', created);
      return Directory(created);
    }
  }

  @override
  Future<Directory> rename(String newPath) => _later(() => renameSync(newPath));

  @override
  Directory renameSync(String newPath) {
    _rename(newPath, _isExpected, ErrorCode.noDirectory);
    return Directory(newPath);
  }

  @override
  Future<Directory> delete({bool recursive = false}) => _later(() {
    deleteSync(recursive: recursive);
    return this;
  });

  @override
  void deleteSync({bool recursive = false}) =>
      _delete(recursive, _isExpected, ErrorCode.noDirectory);

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    final listing = _Listing(recursive, followLinks)..open(this, null);
    try {
      while (listing.isOpen) {
        // Others get their turn between blocks of names.
        final found = await _later(() => listing.take(64));
        for (final (entity, error) in found) {
          if (entity != null) {
            yield entity;
          } else {
            yield* Stream.error(error!);
          }
        }
      }
    } finally {
      listing.close();
    }
  }

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) {
    final listing = _Listing(recursive, followLinks)..open(this, null);
    try {
      final found = <FileSystemEntity>[];
      while (true) {
        final entity = listing.next();
        if (entity == null) return found;
        found.add(entity);
      }
    } finally {
      listing.close();
    }
  }

  @override
  String toString() => "Directory: '$path'";
}

/// A directory that is being listed, below the one that holds it.
final class _Level(
  final DirectoryReader reader,
  final _Directory directory,

  /// What tells a link back to it, if links are followed.
  final FileStatus? status,
  final _Level? above,
) {
  bool isWithin(FileStatus other) {
    for (_Level? level = this; level != null; level = level.above) {
      if (level.status!.isSame(other)) return true;
    }
    return false;
  }
}

/// Walks through a directory, depth first.
final class _Listing(final bool _isRecursive, final bool _followsLinks) {
  _Level? _level;

  /// Why the last directory did not open, until [next] throws it.
  FileSystemException? _error;

  bool get isOpen => _level != null || _error != null;

  void open(_Directory directory, FileStatus? status) {
    final (reader, error) = DirectoryReader.open(directory._name);
    if (reader == null) {
      _error = _failure(-error, 'Directory listing failed', directory.path);
      return;
    }
    _level = _Level(
      reader,
      directory,
      status ??
          (_isRecursive && _followsLinks
              ? directory._status(followsLinks: true)
              : null),
      _level,
    );
  }

  /// The next entry, or null at the end. Throws if the last directory did not
  /// open.
  FileSystemEntity? next() {
    if (_error case final error?) {
      _error = null;
      throw error;
    }
    for (var level = _level; level != null; level = _level) {
      if (level.reader.readName() case final name?) {
        return _entity(level, name);
      }
      level.reader.close();
      _level = level.above;
    }
    return null;
  }

  /// Up to [count] entries, or what [next] throws in place of one. There are
  /// fewer only at the end.
  List<(FileSystemEntity?, FileSystemException?)> take(int count) {
    final found = <(FileSystemEntity?, FileSystemException?)>[];
    while (found.length < count) {
      try {
        final entity = next();
        if (entity == null) break;
        found.add((entity, null));
      } on FileSystemException catch (error) {
        found.add((null, error));
      }
    }
    return found;
  }

  /// The entity with this [name], and opens it if it is to be listed itself.
  FileSystemEntity _entity(_Level level, Bytes name) {
    final native = _joined(level.directory._name, name);
    final path = textOf(native, 0, native.length - 1);
    var kind =
        level.reader.kind ??
        FileStatus.ofPath(native, followsLinks: false)?.kind;
    FileStatus? target;
    if (kind == .link && _followsLinks) {
      target = .ofPath(native, followsLinks: true);
      final isLoop =
          target != null &&
          _isRecursive &&
          target.kind == .directory &&
          level.isWithin(target);
      if (target != null && !isLoop) kind = target.kind;
    }
    switch (kind) {
      case .directory:
        final directory = _Directory(path, native);
        if (_isRecursive) open(directory, target);
        return directory;
      case .link:
        return _Link(path, native);
      case _:
        return _File(path, native);
    }
  }

  void close() {
    for (var level = _level; level != null; level = level.above) {
      level.reader.close();
    }
    _level = null;
  }
}

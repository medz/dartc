part of 'io.dart';

/// What a path can point to.
final class const FileSystemEntityType._(final String _name) {
  static const file = FileSystemEntityType._('file');
  static const directory = FileSystemEntityType._('directory');
  static const link = FileSystemEntityType._('link');
  static const unixDomainSock = FileSystemEntityType._('unixDomainSock');
  static const pipe = FileSystemEntityType._('pipe');

  /// Nothing, or what cannot be looked up.
  static const notFound = FileSystemEntityType._('notFound');

  @Deprecated('Use notFound instead')
  static const NOT_FOUND = notFound;

  static FileSystemEntityType _of(FileStatus? status) => switch (status?.kind) {
    null => notFound,
    .directory => directory,
    .link => link,
    .socket => unixDomainSock,
    .pipe => pipe,
    // Devices are read and written like files.
    .file || .characters || .other => file,
  };

  @override
  String toString() => _name;
}

/// What the system knows about a file, directory or link.
interface class FileStat._(
  /// When data or attributes changed last.
  final DateTime changed,

  /// When data changed last.
  final DateTime modified,

  /// When data was read last.
  final DateTime accessed,
  final FileSystemEntityType type,

  /// The rights in the low bits, as the system encodes them.
  final int mode,

  /// The size in bytes.
  final int size,
) {
  factory _of(FileStatus? status) {
    DateTime time(int? microseconds) =>
        .fromMicrosecondsSinceEpoch(microseconds ?? 0);
    return ._(
      time(status?.changed),
      time(status?.modified),
      time(status?.accessed),
      ._of(status),
      status?.mode ?? 0,
      status?.size ?? -1,
    );
  }

  /// Asks about [path] or what a link there points to. The [type] is
  /// [FileSystemEntityType.notFound] if that fails.
  static Future<FileStat> stat(String path) => switch (IOOverrides.current) {
    null => _later(() => _stat(path)),
    final overrides => overrides.stat(path),
  };

  /// Asks about [path] like [stat].
  static FileStat statSync(String path) => switch (IOOverrides.current) {
    null => _stat(path),
    final overrides => overrides.statSync(path),
  };

  static FileStat _stat(String path) =>
      ._of(.ofPath(toCString(path), followsLinks: true));

  @override
  String toString() =>
      'FileStat: type $type, changed $changed, modified $modified, '
      'accessed $accessed, mode ${modeString()}, size $size';

  /// The rights of the user, the group and others, such as `rwxr-x---`.
  String modeString() {
    const special = ['(sticky) ', '(guid) ', '(suid) '];
    const rights = 'rwxrwxrwx';
    return [
      for (var i = 2; i >= 0; i--)
        if (mode >> 9 + i & 1 != 0) special[i],
      for (var i = 0; i < 9; i++) mode >> 8 - i & 1 != 0 ? rights[i] : '-',
    ].join();
  }
}

/// A file, directory or link.
abstract class FileSystemEntity() {
  String get path;

  /// The path as a URI, which is relative if the path is.
  Uri get uri => .file(path);

  Future<bool> exists();
  bool existsSync();

  Future<FileSystemEntity> rename(String newPath);
  FileSystemEntity renameSync(String newPath);

  /// The path without links, `.` and `..`.
  Future<String> resolveSymbolicLinks() => _later(resolveSymbolicLinksSync);

  String resolveSymbolicLinksSync() {
    final resolved = resolvePath(toCString(path));
    _checked(resolved.$2, 'Cannot resolve symbolic links', path);
    return _textOf(resolved);
  }

  Future<FileStat> stat() => FileStat.stat(path);
  FileStat statSync() => FileStat.statSync(path);

  /// Deletes what is at the path, a link rather than what it points to. With
  /// [recursive] a directory need not be empty.
  Future<FileSystemEntity> delete({bool recursive = false}) => _later(() {
    deleteSync(recursive: recursive);
    return this;
  });

  void deleteSync({bool recursive = false}) =>
      switch (typeSync(path, followLinks: false)) {
        .directory => Directory(path),
        .link => Link(path),
        _ => File(path),
      }.deleteSync(recursive: recursive);

  /// The changes from when the stream is listened to. [events] combines
  /// constants of [FileSystemEvent].
  Stream<FileSystemEvent> watch({
    int events = FileSystemEvent.all,
    bool recursive = false,
  }) => switch (IOOverrides.current) {
    null => _watch(path, events, recursive),
    final overrides => overrides.fsWatch(path, events, recursive),
  };

  /// Whether both paths point to the same object. A link is not its target.
  static Future<bool> identical(String path1, String path2) =>
      switch (IOOverrides.current) {
        null => _later(() => _identical(path1, path2)),
        final overrides => overrides.fseIdentical(path1, path2),
      };

  static bool identicalSync(String path1, String path2) =>
      switch (IOOverrides.current) {
        null => _identical(path1, path2),
        final overrides => overrides.fseIdenticalSync(path1, path2),
      };

  static bool _identical(String path1, String path2) {
    FileStatus status(String path) =>
        .ofPath(toCString(path), followsLinks: false) ??
        (throw _failure(ErrorCode.noFile, 'Cannot compare paths', path));
    return status(path1).isSame(status(path2));
  }

  bool get isAbsolute => _isAbsolute(path);

  /// This entity with an absolute path.
  FileSystemEntity get absolute;

  String get _absolutePath {
    if (isAbsolute) return path;
    final current = Directory.current.path;
    if (!system.isWindows) return _within(current, path);
    // Without its drive a path starts at the root of the current one, and with
    // one but no root at the current directory there.
    final start = _isSeparator(path, 0) ? 1 : (path.startsWith(':', 1) ? 2 : 0);
    return start == 0
        ? _within(current, path)
        : _within(
            absoluteWindowsPath(path.substring(0, start)),
            path.substring(start),
          );
  }

  static bool get isWatchSupported => switch (IOOverrides.current) {
    // iOS keeps the events of its file system to itself.
    null => !(system.isDarwin && system.isMobile),
    final overrides => overrides.fsWatchIsSupported(),
  };

  /// What [path] points to, or a link if it is one and [followLinks] is false.
  static Future<FileSystemEntityType> type(
    String path, {
    bool followLinks = true,
  }) => switch (IOOverrides.current) {
    null => _later(() => _type(path, followLinks)),
    final overrides => overrides.fseGetType(path, followLinks),
  };

  static FileSystemEntityType typeSync(
    String path, {
    bool followLinks = true,
  }) => switch (IOOverrides.current) {
    null => _type(path, followLinks),
    final overrides => overrides.fseGetTypeSync(path, followLinks),
  };

  static FileSystemEntityType _type(String path, bool followLinks) =>
      ._of(.ofPath(toCString(path), followsLinks: followLinks));

  static Future<bool> isLink(String path) async =>
      await type(path, followLinks: false) == .link;
  static Future<bool> isFile(String path) async => await type(path) == .file;
  static Future<bool> isDirectory(String path) async =>
      await type(path) == .directory;

  static bool isLinkSync(String path) =>
      typeSync(path, followLinks: false) == .link;
  static bool isFileSync(String path) => typeSync(path) == .file;
  static bool isDirectorySync(String path) => typeSync(path) == .directory;

  /// The path before the last component, or `.` if there is none.
  static String parentOf(String path) {
    final root = _rootOf(path);
    int trim(int end) {
      while (end > root && _isSeparator(path, end - 1)) {
        end--;
      }
      return end;
    }

    var last = trim(path.length);
    while (last > root && !_isSeparator(path, last - 1)) {
      last--;
    }
    return last == 0 ? '.' : path.substring(0, trim(last));
  }

  Directory get parent => Directory(parentOf(path));
}

/// What the entities at a path of the system share.
abstract class _Entity(
  @override final String path,

  /// The path for the system. Its bytes need not be UTF-8.
  final Bytes _name,
) extends FileSystemEntity {
  FileStatus? _status({required bool followsLinks}) =>
      .ofPath(_name, followsLinks: followsLinks);

  @override
  Future<bool> exists() => _later(existsSync);

  @override
  String resolveSymbolicLinksSync() {
    final resolved = resolvePath(_name);
    _checked(resolved.$2, 'Cannot resolve symbolic links', path);
    return _textOf(resolved);
  }

  @override
  Uri get uri => .file(path);

  /// Deletes what is at the path if [isExpected] knows what it points to, or
  /// anything if [recursive].
  void _delete(
    bool recursive,
    bool Function(FileKind) isExpected,
    int otherwise, {
    bool followsLinks = true,
  }) {
    const message = 'Deletion failed';
    final itself = _status(followsLinks: false);
    if (itself == null) throw _failure(ErrorCode.noFile, message, path);
    if (recursive) {
      _checked(_deleteTree(_name, itself.kind), message, path);
      return;
    }
    final found = followsLinks ? _status(followsLinks: true) : itself;
    if (found == null || !isExpected(found.kind)) {
      throw _failure(
        found == null ? ErrorCode.noFile : otherwise,
        message,
        path,
      );
    }
    _checked(
      itself.kind == .directory ? removeDirectory(_name) : removeFile(_name),
      message,
      path,
    );
  }

  /// Renames what is at the path if it points to what [isExpected] knows.
  void _rename(
    String newPath,
    bool Function(FileKind) isExpected,
    int otherwise, {
    bool followsLinks = true,
  }) {
    const message = 'Rename failed';
    final kind = _status(followsLinks: followsLinks)?.kind;
    if (kind == null) throw _failure(ErrorCode.noFile, message, path);
    if (!isExpected(kind)) throw _failure(otherwise, message, path);
    _checked(renameFile(_name, toCString(newPath)), message, path);
  }
}

/// What a directory holds. The [kind] is null where the system does not tell.
final class _Entry(final Bytes path, final FileKind? kind);

/// Deletes the entity of this [kind] with all it holds. Gives an error code of
/// the system.
int _deleteTree(Bytes path, FileKind kind) {
  if (kind != .directory) return removeFile(path);
  final (reader, error) = DirectoryReader.open(path);
  if (reader == null) return error;
  // A directory that changes while it is read may repeat or skip names.
  final entries = [
    for (Bytes? name; (name = reader.readName()) != null;)
      _Entry(_joined(path, name!), reader.kind),
  ];
  reader.close();
  for (final _Entry(:path, :kind) in entries) {
    final known = kind ?? FileStatus.ofPath(path, followsLinks: false)?.kind;
    final result = _deleteTree(path, known ?? .other);
    if (result < 0) return result;
  }
  return removeDirectory(path);
}

/// The path of [name] in [directory], which has a zero at its end.
Bytes _joined(Bytes directory, Bytes name) {
  const slash = 0x2f;
  final separator = system.isWindows ? 0x5c : slash;
  var length = directory.length - 1;
  if (length > 0) {
    final last = directory.getUint8(length - 1);
    if (last == slash || last == separator) length--;
  }
  return Bytes(length + name.length + 2)
    ..copy(0, directory, 0, length)
    ..set8(length, separator)
    ..copy(length + 1, name, 0, name.length);
}

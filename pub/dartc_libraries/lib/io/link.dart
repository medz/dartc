part of 'io.dart';

/// A symbolic link.
abstract interface class Link implements FileSystemEntity {
  factory(String path) => switch (IOOverrides.current) {
    null => _Link(path, toCString(path)),
    final overrides => overrides.createLink(path),
  };

  factory fromRawPath(Uint8List rawPath) =>
      _Link(_decoded(rawPath), _toCString(rawPath));

  factory fromUri(Uri uri) => Link(uri.toFilePath());

  /// Creates the link, and with [recursive] the directories that are to hold
  /// it. The [target] need not exist.
  Future<Link> create(String target, {bool recursive = false});
  void createSync(String target, {bool recursive = false});

  /// Lets the link point to [target] from now on.
  Future<Link> update(String target);
  void updateSync(String target);

  @override
  Future<String> resolveSymbolicLinks();
  @override
  String resolveSymbolicLinksSync();
  @override
  Future<Link> rename(String newPath);
  @override
  Link renameSync(String newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false});
  @override
  void deleteSync({bool recursive = false});
  @override
  Link get absolute;

  /// The path that the link holds. If it is relative, then to the directory of
  /// the link.
  Future<String> target();
  String targetSync();
}

final class _Link(super.path, super._name) extends _Entity implements Link {
  static bool _isExpected(FileKind kind) => kind == .link;

  // What the system says about a file that is no link.
  static const _noLink = 22;

  @override
  bool existsSync() => _status(followsLinks: false)?.kind == .link;

  @override
  Link get absolute => Link(_absolutePath);

  @override
  Future<Link> create(String target, {bool recursive = false}) => _later(() {
    createSync(target, recursive: recursive);
    return this;
  });

  @override
  void createSync(String target, {bool recursive = false}) {
    if (recursive) parent.createSync(recursive: true);
    _checked(
      makeLink(_name, toCString(target)),
      "Cannot create link to target '$target'",
      path,
    );
  }

  @override
  Future<Link> update(String target) => _later(() {
    updateSync(target);
    return this;
  });

  @override
  void updateSync(String target) {
    deleteSync();
    createSync(target);
  }

  @override
  Future<Link> rename(String newPath) => _later(() => renameSync(newPath));

  @override
  Link renameSync(String newPath) {
    _rename(newPath, _isExpected, _noLink, followsLinks: false);
    return Link(newPath);
  }

  @override
  Future<Link> delete({bool recursive = false}) => _later(() {
    deleteSync(recursive: recursive);
    return this;
  });

  @override
  void deleteSync({bool recursive = false}) =>
      _delete(recursive, _isExpected, _noLink, followsLinks: false);

  @override
  Future<String> target() => _later(targetSync);

  @override
  String targetSync() {
    final target = readLink(_name);
    _checked(target.$2, 'Cannot get target of link', path);
    return _textOf(target);
  }

  @override
  String toString() => "Link: '$path'";
}

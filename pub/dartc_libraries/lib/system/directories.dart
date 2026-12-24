part of 'system.dart';

// Changes to directories: what they list, not what is in the files.

int removeFile(Bytes path) => isWindows
    ? _removeWindowsFile(path)
    : isDarwin
    ? _checked(_unlink(addressOf(path)))
    : systemCall(_Call.unlinkAt, _linuxCurrentDirectory, addressOf(path));

int removeDirectory(Bytes path) {
  if (isWindows) return _calledFor(path, _removeDirectory);
  const forDirectory = 0x200;
  return isDarwin
      ? _checked(_rmdir(addressOf(path)))
      : systemCall(
          _Call.unlinkAt,
          _linuxCurrentDirectory,
          addressOf(path),
          forDirectory,
        );
}

/// [mode] loses the rights that the process masks.
int makeDirectory(Bytes path, [int mode = 0x1ff]) => isWindows
    ? _calledFor(path, (name) => _createDirectory(name, 0))
    : isDarwin
    ? _checked(_mkdir(addressOf(path), mode))
    : systemCall(
        _Call.makeDirectoryAt,
        _linuxCurrentDirectory,
        addressOf(path),
        mode,
      );

int renameFile(Bytes from, Bytes to) => isWindows
    ? _renameWindowsFile(from, to)
    : isDarwin
    ? _checked(_rename(addressOf(from), addressOf(to)))
    : systemCall(
        _Call.renameAt,
        _linuxCurrentDirectory,
        addressOf(from),
        _linuxCurrentDirectory,
        addressOf(to),
      );

int makeLink(Bytes path, Bytes target) => isWindows
    ? _makeWindowsLink(path, target)
    : isDarwin
    ? _checked(_symlink(addressOf(target), addressOf(path)))
    : systemCall(
        _Call.symbolicLinkAt,
        addressOf(target),
        _linuxCurrentDirectory,
        addressOf(path),
      );

int changeDirectory(Bytes path) => isWindows
    ? _calledFor(path, _setCurrentDirectory)
    : isDarwin
    ? _checked(_chdir(addressOf(path)))
    : systemCall(_Call.changeDirectory, addressOf(path));

/// The target of the link at [path] and how many bytes it has, or an error.
(Bytes, int) readLink(Bytes path) {
  if (isWindows) return _readWindowsLink(path);
  for (var size = 256; ; size *= 2) {
    final target = Bytes(size);
    final length = isDarwin
        ? _checked(_readlink(addressOf(path), addressOf(target), size))
        : systemCall(
            _Call.readLinkAt,
            _linuxCurrentDirectory,
            addressOf(path),
            addressOf(target),
            size,
          );
    if (length < size) return (target, length);
  }
}

/// The path without links, `.` or `..` of what [path] names, and how many bytes
/// it has, or an error.
(Bytes, int) resolvePath(Bytes path) {
  if (isWindows) return _resolveWindowsPath(path);
  if (isDarwin) {
    // PATH_MAX of macOS.
    final result = Bytes(1024);
    if (_realpath(addressOf(path), addressOf(result)) == 0) {
      return (result, _checked(-1));
    }
    var length = 0;
    while (result.getUint8(length) != 0) {
      length++;
    }
    return (result, length);
  }
  // The kernel knows the path of a file that is open, even if only its place
  // is, which needs no right to read it.
  const onlyPlace = 0x200000;
  final file = openFile(path, onlyPlace);
  if (file < 0) return (path, file);
  final result = readLink(toCString('/proc/self/fd/$file'));
  closeFile(file);
  return result;
}

/// Reads the names in a directory one after the other.
abstract interface class DirectoryReader() {
  /// Gives an error code if [path] cannot be opened.
  static (DirectoryReader?, int) open(Bytes path) =>
      isWindows ? _WindowsReader.open(path) : _UnixReader.open(path);

  /// The kind of the last name, or null if the file system does not tell.
  FileKind? get kind;

  /// The next name, or null at the end.
  Bytes? readName();

  void close();
}

final class _UnixReader._(
  /// A `DIR` on macOS and a descriptor on Linux.
  final int _directory,
) implements DirectoryReader {
  static (DirectoryReader?, int) open(Bytes path) {
    final int directory;
    if (isDarwin) {
      directory = _opendir(addressOf(path));
      if (directory == 0) return (null, _checked(-1));
    } else {
      directory = openFile(path, OpenFlags.directory);
      if (directory < 0) return (null, directory);
    }
    return (_UnixReader._(directory), 0);
  }

  // On Linux, the records that wait in the buffer.
  late final _buffer = Bytes(32768);
  var _next = 0;
  var _end = 0;

  @override
  FileKind? kind;

  @override
  Bytes? readName() {
    while (true) {
      final Bytes record;
      final int start;
      if (isDarwin) {
        final entry = _readdir(_directory);
        if (entry == 0) return null;
        record = .at(entry, loadUint16(entry + 16));
        start = 21;
      } else {
        if (_next == _end) {
          _next = 0;
          _end = systemCall(
            _Call.readDirectory,
            _directory,
            addressOf(_buffer),
            _buffer.length,
          );
          if (_end <= 0) {
            _end = 0;
            return null;
          }
        }
        final length = _buffer.getUint16(_next + 16);
        record = Bytes(length)..copy(0, _buffer, _next, length);
        _next += length;
        start = 19;
      }
      kind = switch (record.getUint8(isDarwin ? 20 : 18)) {
        1 => .pipe,
        2 => .characters,
        4 => .directory,
        8 => .file,
        10 => .link,
        12 => .socket,
        6 => .other,
        _ => null,
      };
      var length = 0;
      while (record.getUint8(start + length) != 0) {
        length++;
      }
      // Not the directory itself or the one that holds it.
      const dot = 0x2e;
      if (length <= 2 &&
          record.getUint8(start) == dot &&
          record.getUint8(start + length - 1) == dot) {
        continue;
      }
      return Bytes(length)..copy(0, record, start, length);
    }
  }

  @override
  void close() => isDarwin ? _closedir(_directory) : closeFile(_directory);
}

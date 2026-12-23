part of 'system.dart';

/// What the system knows about a file.
final class FileStatus._(final Bytes _bytes) {
  /// The status at [path], or null if there is none. [followsLinks] asks for
  /// what a link there points to.
  static FileStatus? ofPath(Bytes path, {required bool followsLinks}) {
    if (isWindows) {
      const readsAttributes = 0x80;
      final file = _openPlace(
        path,
        readsAttributes,
        followsLinks: followsLinks,
      );
      if (file < 0) return null;
      final status = ofFile(file);
      closeFile(file);
      if (status != null && status.kind == .file && _namesProgram(path)) {
        status._bytes.set16(28, status.mode | 0x49);
      }
      return status;
    }
    final status = FileStatus._(Bytes(_size));
    final result = status._bytes;
    final code = isDarwin
        ? followsLinks
              ? _stat(addressOf(path), addressOf(result))
              : _lstat(addressOf(path), addressOf(result))
        : _statx(
            _linuxCurrentDirectory,
            path,
            result,
            followsLinks ? 0 : 0x100,
          );
    return code < 0 ? null : status;
  }

  static FileStatus? ofFile(int file) {
    if (isWindows) {
      final bytes = _windowsStatus(_handleOf(file));
      return bytes == null ? null : FileStatus._(bytes);
    }
    const emptyPath = 0x1000;
    final status = FileStatus._(Bytes(_size));
    final code = isDarwin
        ? _fstat(file, addressOf(status._bytes))
        : _statx(file, Bytes(1), status._bytes, emptyPath);
    return code < 0 ? null : status;
  }

  static int _statx(int directory, Bytes path, Bytes result, int flags) =>
      systemCall(
        _Call.status,
        directory,
        addressOf(path),
        flags,
        // What the older stat gives.
        0x7ff,
        addressOf(result),
      );

  // A `struct stat` on macOS and a `struct statx` elsewhere.
  static const _size = 256;

  int get mode => _bytes.getUint16(isDarwin ? 4 : 28);
  int get size => _bytes.getInt64(isDarwin ? 96 : 40);

  FileKind get kind => switch (mode & 0xf000) {
    0x8000 => .file,
    0x4000 => .directory,
    0xa000 => .link,
    0xc000 => .socket,
    0x1000 => .pipe,
    0x2000 => .characters,
    _ => .other,
  };

  /// Whether both are the same file.
  bool isSame(FileStatus other) =>
      _inode == other._inode && _device == other._device;

  int get _inode => _bytes.getInt64(isDarwin ? 8 : 32);
  int get _device => isDarwin ? _bytes.getInt32(0) : _bytes.getInt64(136);

  // Times in microseconds.
  int get accessed => _time(isDarwin ? 32 : 64);
  int get modified => _time(isDarwin ? 48 : 112);
  int get changed => _time(isDarwin ? 64 : 96);
  int get created => _time(80);

  int _time(int at) =>
      _bytes.getInt64(at) * 1000000 + _bytes.getUint32(at + 8) ~/ 1000;
}

enum FileKind() {
  file,
  directory,
  link,
  socket,
  pipe,
  characters,
  other,
}

/// Sets the times of the file at [path] in microseconds. Null leaves one as it
/// is.
int setFileTimes(Bytes path, int? accessed, int? modified) {
  if (isWindows) return _setWindowsTimes(path, accessed, modified);
  final times = Bytes(32);
  void set(int at, int? time) {
    if (time == null) {
      times.set64(at + 8, isDarwin ? -2 : 0x3ffffffe);
    } else {
      final micros = time % 1000000;
      times
        ..set64(at, (time - micros) ~/ 1000000)
        ..set64(at + 8, micros * 1000);
    }
  }

  set(0, accessed);
  set(16, modified);
  return isDarwin
      ? _checked(
          _utimensat(
            _macCurrentDirectory,
            addressOf(path),
            addressOf(times),
            0,
          ),
        )
      : systemCall(
          _Call.setTimes,
          _linuxCurrentDirectory,
          addressOf(path),
          addressOf(times),
        );
}

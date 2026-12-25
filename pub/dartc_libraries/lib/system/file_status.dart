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
        status._bytes.set16(_modeAt, status.mode | 0x49);
      }
      return status;
    }
    final status = FileStatus._(Bytes.unset(_size));
    final result = status._bytes;
    final code = isDarwin
        ? followsLinks
              ? _stat(addressOf(path), addressOf(result))
              : _lstat(addressOf(path), addressOf(result))
        : systemCall(
            _Call.statusAt,
            _linuxCurrentDirectory,
            addressOf(path),
            addressOf(result),
            followsLinks ? 0 : 0x100,
          );
    return code < 0 ? null : status;
  }

  static FileStatus? ofFile(int file) {
    if (isWindows) {
      final bytes = _windowsStatus(_handleOf(file));
      return bytes == null ? null : FileStatus._(bytes);
    }
    final status = FileStatus._(Bytes.unset(_size));
    final code = isDarwin
        ? _fstat(file, addressOf(status._bytes))
        : systemCall(_Call.status, file, addressOf(status._bytes));
    return code < 0 ? null : status;
  }

  // A `struct stat` of macOS, or of Linux for all others.
  static const _size = 144;
  static int get _modeAt => isDarwin
      ? 4
      : isArm64
      ? 16
      : 24;

  int get mode => _bytes.getUint16(_modeAt);
  int get size => _bytes.getInt64(isDarwin ? 96 : 48);

  FileKind get kind => switch (mode & 0xf000) {
    0x8000 => .file,
    0x4000 => .directory,
    0xa000 => .link,
    0xc000 => .socket,
    0x1000 => .pipe,
    0x2000 => .characters,
    _ => .other,
  };

  /// Whether this is a pipe of a file system on macOS, where others are on no
  /// device.
  bool get isNamedPipe => isDarwin && kind == .pipe && _device != 0;

  /// Whether both are the same file.
  bool isSame(FileStatus other) =>
      _inode == other._inode && _device == other._device;

  int get _inode => _bytes.getInt64(8);
  int get _device => isDarwin ? _bytes.getInt32(0) : _bytes.getInt64(0);

  // Times in microseconds.
  int get accessed => _time(isDarwin ? 32 : 72);
  int get modified => _time(isDarwin ? 48 : 88);
  int get changed => _time(isDarwin ? 64 : 104);

  /// When it was made, which only macOS tells.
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

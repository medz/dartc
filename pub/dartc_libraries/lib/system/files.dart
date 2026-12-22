part of 'system.dart';

/// How a file is opened. The systems differ in all but the first.
abstract final class OpenFlags() {
  static const read = 0;
  static int get closeOnExec => isMacOS ? 0x1000000 : 0x80000;
}

int openFile(Bytes path, int flags, [int mode = 0]) => isMacOS
    ? _checked(_open(addressOf(path), flags, mode))
    : systemCall(
        _Call.openAt,
        _linuxCurrentDirectory,
        addressOf(path),
        flags,
        mode,
      );

int closeFile(int file) =>
    isMacOS ? _checked(_close(file)) : systemCall(_Call.close, file);

/// Reads up to [count] bytes to [at] in [bytes]. Gives 0 at the end.
int readFile(int file, Bytes bytes, int at, int count) {
  while (true) {
    final result = isMacOS
        ? _checked(_read(file, addressOf(bytes) + at, count))
        : systemCall(_Call.read, file, addressOf(bytes) + at, count);
    if (result != -ErrorCode.interrupted) return result;
  }
}

/// The whole file at [path] and how many bytes it has, or null if it cannot be
/// read. For files of the system, some of which do not tell their size.
(Bytes, int)? readSystemFile(String path) {
  final file = openFile(
    toCString(path),
    OpenFlags.read | OpenFlags.closeOnExec,
  );
  if (file < 0) return null;
  var bytes = Bytes(4096);
  var length = 0;
  while (true) {
    final count = readFile(file, bytes, length, bytes.length - length);
    if (count <= 0) {
      closeFile(file);
      return count < 0 ? null : (bytes, length);
    }
    length += count;
    if (length == bytes.length) {
      bytes = Bytes(2 * length)..copy(0, bytes, 0, length);
    }
  }
}

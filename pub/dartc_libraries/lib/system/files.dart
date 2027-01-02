part of 'system.dart';

/// How a file is opened. The systems differ in all but the first three.
abstract final class OpenFlags() {
  static const read = 0;
  static const write = 1;
  static const readWrite = 2;
  static int get create => isDarwin ? 0x200 : 0x40;
  static int get exclusive => isDarwin ? 0x800 : 0x80;
  static int get truncate => isDarwin ? 0x400 : 0x200;
  static int get append => isDarwin ? 8 : 0x400;
  static int get nonBlocking => isDarwin ? 4 : 0x800;
  static int get closeOnExec => isDarwin ? 0x1000000 : 0x80000;

  /// Refuses what is no directory.
  static int get directory => isDarwin
      ? 0x100000
      : isArm64
      ? 0x4000
      : 0x10000;
}

/// Opens the file at [path]. No other program that this one starts gets it.
int openFile(Bytes path, int flags, [int mode = 0]) {
  if (isWindows) return _own(_openWindowsFile(path, flags));
  final all = flags | OpenFlags.closeOnExec;
  return _own(
    _retried(
      () => isDarwin
          ? _checked(_open(addressIn(path), all, mode))
          : systemCall(
              _Call.openAt,
              _linuxCurrentDirectory,
              addressIn(path),
              all,
              mode,
            ),
    ),
  );
}

int closeFile(int file) {
  _disown(file);
  final result = _release(file);
  if (isWindows) _forgetWindowsFile(file);
  return result;
}

/// Closes [file] without any object.
int _release(int file) => isDarwin
    ? _checked(_close(file))
    : isWindows
    ? _releaseWindowsFile(file)
    : systemCall(_Call.close, file);

/// Reads up to [count] bytes to [at] in [bytes]. Gives 0 at the end.
int readFile(int file, Bytes bytes, int at, int count) => _retried(
  () => isDarwin
      ? _checked(_read(file, addressIn(bytes) + at, count))
      : isWindows
      ? _readWindowsFile(file, bytes, at, count)
      : systemCall(_Call.read, file, addressIn(bytes) + at, count),
);

/// Writes up to [count] bytes from [at] in [bytes] and gives their number.
int writeFile(int file, Bytes bytes, int at, int count) => _retried(
  () => isDarwin
      ? _checked(_write(file, addressIn(bytes) + at, count))
      : isWindows
      ? _writeWindowsFile(file, bytes, at, count)
      : systemCall(_Call.write, file, addressIn(bytes) + at, count),
);

/// Writes [text] to the standard error stream.
void writeErrorText(String text) {
  const errors = 2;
  final length = utf8Length(text, 0, text.length);
  final bytes = Bytes.unset(length);
  writeUtf8(bytes, 0, length, text, 0, text.length);
  writeWholeFile(errors, bytes, 0, length);
}

/// Writes all [count] bytes to a file that waits for them. Gives 0.
int writeWholeFile(int file, Bytes bytes, int at, int count) {
  for (var done = 0; done < count;) {
    final result = writeFile(file, bytes, at + done, count - done);
    if (result == -ErrorCode.again) {
      waitForFile(file, forWriting: true);
    } else if (result < 0) {
      return result;
    } else {
      done += result;
    }
  }
  return 0;
}

enum SeekFrom() {
  start,
  current,
  end,
}

int seekFile(int file, int offset, SeekFrom from) => isDarwin
    ? _checked(_lseek(file, offset, from.index))
    : isWindows
    ? _seekWindowsFile(file, offset, from)
    : systemCall(_Call.seek, file, offset, from.index);

int truncateFile(int file, int length) => _retried(
  () => isDarwin
      ? _checked(_ftruncate(file, length))
      : isWindows
      ? _truncateWindowsFile(file, length)
      : systemCall(_Call.truncate, file, length),
);

/// Waits until the device has what was written.
int synchronizeFile(int file) => _retried(
  () => isDarwin
      ? _checked(_fsync(file))
      : isWindows
      ? _called(_flushFile(_handleOf(file)))
      : systemCall(_Call.synchronize, file),
);

/// Waits until the device has [count] bytes of [file] from [at] on, while
/// twice as many after them start their way there, so that it never runs out
/// of work. Only [synchronizeFile] brings the size and place of them there too.
/// An error is told once, so that the latter may not know of it. Only Linux has
/// this.
int synchronizePart(int file, int at, int count) {
  if (isDarwin || isWindows) return 0;
  const start = 2;
  const startAndWait = 7;
  systemCall(_Call.synchronizePart, file, at + count, 2 * count, start);
  return _retried(
    () => systemCall(_Call.synchronizePart, file, at, count, startAndWait),
  );
}

int _control(int file, int command, int argument) => isDarwin
    ? _checked(_fcntl(file, command, argument))
    : systemCall(_Call.control, file, command, argument);

/// On Windows how a file is opened says that.
int setNonBlocking(int file, {required bool isNonBlocking}) {
  if (isWindows) return 0;
  const getFlags = 3;
  const setFlags = 4;
  final flags = _control(file, getFlags, 0);
  if (flags < 0) return flags;
  final flag = OpenFlags.nonBlocking;
  return _control(file, setFlags, isNonBlocking ? flags | flag : flags & ~flag);
}

enum LockKind() {
  shared,
  exclusive,
  none,
}

/// Locks [length] bytes from [start] for this process, or all after them if
/// [length] is 0. Waits for others only if [waits].
int lockFile(
  int file,
  LockKind kind,
  int start,
  int length, {
  required bool waits,
}) {
  if (isWindows) {
    return _lockWindowsFile(file, kind, start, length, waits: waits);
  }
  final Bytes lock;
  final int command;
  if (isDarwin) {
    // off_t start, off_t length, pid_t, short type, short whence.
    lock = Bytes(24)
      ..set64(0, start)
      ..set64(8, length)
      ..set16(20, const [1, 3, 2][kind.index]);
    command = waits ? 9 : 8;
  } else {
    // short type, short whence, off_t start, off_t length, pid_t.
    lock = Bytes(32)
      ..set16(0, kind.index)
      ..set64(8, start)
      ..set64(16, length);
    command = waits ? 7 : 6;
  }
  return _retried(() => _control(file, command, addressIn(lock)));
}

/// Makes a pipe and gives the ends for reading and for writing, or an error in
/// both. Another program may get one of them.
(int, int) makePipe({bool givesReader = false, bool givesWriter = false}) {
  final (reader, writer) = isWindows
      ? _makeWindowsPipe(givesReader: givesReader, givesWriter: givesWriter)
      : _makeSharedPipe();
  return (_own(reader), _own(writer));
}

/// A pipe of Unix that no isolate owns.
(int, int) _makeSharedPipe() {
  final files = Bytes(8);
  final result = isDarwin
      ? _checked(_pipe(addressIn(files)))
      : systemCall(_Call.pipe, addressIn(files), OpenFlags.closeOnExec);
  if (result < 0) return (result, result);
  ignoreBrokenPipes();
  final ends = (files.getInt32(0), files.getInt32(4));
  if (isDarwin) {
    const setFlags = 2;
    _control(ends.$1, setFlags, 1);
    _control(ends.$2, setFlags, 1);
  }
  return ends;
}

/// The whole file at [path] and how many bytes it has, or null if it cannot be
/// read. For files of the system, some of which do not tell their size.
(Bytes, int)? readSystemFile(String path) {
  final file = openFile(toCString(path), OpenFlags.read);
  if (file < 0) return null;
  final contents = readRest(file, 4096);
  closeFile(file);
  return contents.$2 < 0 ? null : contents;
}

/// What is left of [file], and how many bytes that is or an error. [size] is
/// what the system tells of it.
(Bytes, int) readRest(int file, int size) {
  final contents = FileContents.ofSize(file, size);
  while (contents.readMore()) {
    if (contents._isEmpty) waitForFile(file, forWriting: false);
  }
  return contents.result;
}

/// What is left of [first] and of [second], which are read as they become
/// ready. Closes them.
((Bytes, int), (Bytes, int)) readBoth(int first, int second) {
  final (one, other) = (FileContents(first, 4096), FileContents(second, 4096));
  final open = [one, other];
  while (open.isNotEmpty) {
    final ready = _waitForAny([for (final contents in open) contents.file]);
    for (var i = open.length - 1; i >= 0; i--) {
      if (!ready[i] || open[i].readMore()) continue;
      closeFile(open.removeAt(i).file);
    }
  }
  return (one.result, other.result);
}

/// What was read of a file so far.
final class FileContents(final int file, int size) {
  var _bytes = Bytes(size);
  var _length = 0;
  var _error = 0;

  /// Whether the file had nothing at the last attempt.
  var _isEmpty = false;

  /// For a file that has [size] by what the system tells. One byte more finds
  /// the end without another block. Some files of the system tell that they are
  /// empty, and give no more than what the first attempt asks for.
  new ofSize(int file, int size) : this(file, size == 0 ? 4096 : size + 1);

  /// Reads once, but no more than [most] bytes. False at the end or after an
  /// error.
  bool readMore([int most = _any]) {
    if (_length == _bytes.length) {
      final larger = _length < 65536 ? 65536 : 2 * _length;
      _bytes = Bytes(larger)..copy(0, _bytes, 0, _length);
    }
    final room = _bytes.length - _length;
    final count = readFile(file, _bytes, _length, room < most ? room : most);
    _isEmpty = count == -ErrorCode.again;
    if (_isEmpty) return true;
    if (count < 0) _error = count;
    if (count <= 0) return false;
    _length += count;
    return true;
  }

  static const _any = 1 << 62;

  bool get isEmpty => _isEmpty;
  Bytes get bytes => _bytes;
  int get length => _length;

  /// Reads to the beginning again.
  void clear() => _length = 0;

  (Bytes, int) get result => (_bytes, _error < 0 ? _error : _length);
}

/// Replaces what [target] holds by what [source] does.
int copyContents(int source, int target) {
  final result = truncateFile(target, 0);
  if (result < 0) return result;
  if (isWindows) return _copyRest(source, target);
  if (isDarwin) {
    const onlyData = 8;
    return _checked(_fcopyfile(source, target, 0, onlyData));
  }
  while (true) {
    final count = systemCall(_Call.sendFile, target, source, 0, 1 << 30);
    if (count <= 0) return count;
  }
}

/// Whether a read or a write of [file] would not wait. At the end of a file or
/// after an error it would not.
bool isFileReady(int file, {required bool forWriting}) =>
    _waitForAny([file], forWriting: forWriting, most: 0)[0];

/// Waits until [file] can be read or written, for descriptors that do not wait
/// themselves. Waits no longer than [most] nanoseconds unless it is negative.
void waitForFile(int file, {required bool forWriting, int most = -1}) {
  _waitForAny([file], forWriting: forWriting, most: most);
}

/// Waits for one of [files] and gives which of them are ready.
List<bool> _waitForAny(
  List<int> files, {
  bool forWriting = false,
  int most = -1,
}) {
  if (isWindows) {
    return _waitForRecords(files, forWriting: forWriting, most: most);
  }
  if (isDarwin) return _selected(files, forWriting: forWriting, most: most);
  // Each is a `struct pollfd` with the file, the events to wait for and those
  // that happened.
  const input = 1;
  const output = 4;
  final count = files.length;
  final entries = Bytes(8 * count);
  for (final (i, file) in files.indexed) {
    entries
      ..set32(8 * i, file)
      ..set16(8 * i + 4, forWriting ? output : input);
  }
  final time = Bytes(16)
    ..set64(0, most ~/ 1000000000)
    ..set64(8, most % 1000000000);
  systemCall(
    _Call.poll,
    addressIn(entries),
    count,
    most < 0 ? 0 : addressIn(time),
    0,
  );
  return [for (var i = 0; i < count; i++) entries.getInt16(8 * i + 6) != 0];
}

/// The same on macOS, where `poll` does not tell that the other side of a pipe
/// with a name was closed. This does until a read finds the end, and then waits
/// for the next writer.
List<bool> _selected(
  List<int> files, {
  required bool forWriting,
  required int most,
}) {
  final end = files.reduce((a, b) => a > b ? a : b) + 1;
  // A bit for each descriptor.
  final set = Bytes((end + 31) ~/ 32 * 4);
  for (final file in files) {
    set.set8(file ~/ 8, set.getUint8(file ~/ 8) | 1 << file % 8);
  }
  // Microseconds, of which a part counts as a whole.
  final left = (most + 999) ~/ 1000;
  final time = Bytes(16)
    ..set64(0, left ~/ 1000000)
    ..set64(8, left % 1000000);
  final place = addressIn(set);
  final result = _checked(
    _select(
      end,
      forWriting ? 0 : place,
      forWriting ? place : 0,
      0,
      most < 0 ? 0 : addressIn(time),
    ),
  );
  // An error leaves the bits. That of a signal makes no file ready, any other
  // comes again with the read or write.
  return [
    for (final file in files)
      result != -ErrorCode.interrupted &&
          set.getUint8(file ~/ 8) >> file % 8 & 1 != 0,
  ];
}

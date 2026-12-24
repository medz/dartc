part of 'system.dart';

/// The handle of [file].
int _handleOf(int file) => file < 3
    ? _standardHandle(-10 - file)
    : _isRecord(file)
    ? loadInt64(_recordOf(file) + _recordObject)
    : file;

/// The writers of a pipe are gone.
const _brokenPipe = 109;

const _readAccess = 0x80000000;
const _writeAccess = 0x40000000;
const _openExisting = 3;

/// Opens the directory or file at [path], or the link itself, for what
/// [access] says.
int _openPlace(Bytes path, int access, {bool followsLinks = true}) {
  const evenDirectories = 0x02000000;
  const linkItself = 0x00200000;
  final name = _widePath(path);
  return _openHandle(
    name,
    access,
    _openExisting,
    evenDirectories | (followsLinks ? 0 : linkItself),
  );
}

/// Others can read, write, rename and delete what is open.
int _openHandle(Bytes name, int access, int disposition, int flags) {
  const sharing = 7;
  final file = _createFile(
    addressOf(name),
    access,
    sharing,
    0,
    disposition,
    flags,
    0,
  );
  return file == -1 ? -_failureCode() : file;
}

int _openWindowsFile(Bytes path, int flags) {
  // Every right to write but that to replace what is there.
  const onlyAppends = 0x120114;
  final writes = flags & OpenFlags.append != 0 ? onlyAppends : _writeAccess;
  final access = switch (flags & 3) {
    OpenFlags.read => _readAccess,
    OpenFlags.write => writes,
    _ => _readAccess | writes,
  };
  final creates = flags & OpenFlags.create != 0;
  final truncates = flags & OpenFlags.truncate != 0;
  final disposition = creates && flags & OpenFlags.exclusive != 0
      ? 1
      : creates
      ? (truncates ? 2 : 4)
      : truncates
      ? 5
      : _openExisting;
  const normal = 0x80;
  return _openHandle(_widePath(path), access, disposition, normal);
}

int _releaseWindowsFile(int file) => _isRecord(file)
    ? _releaseRecord(_recordOf(file))
    : _isSocket(file)
    ? _asked(_closeSocket(_socketOf(file)))
    : _called(_closeHandle(_handleOf(file)));

void _forgetWindowsFile(int file) {
  if (_isRecord(file)) {
    _reuseRecord(_recordOf(file));
  } else if (_isSocket(file)) {
    _tokens.remove(_serials.remove(file));
  }
}

int _readWindowsFile(int file, Bytes bytes, int at, int count) {
  if (_isRecord(file)) return _readRecord(file, bytes, at, count);
  if (_isSocket(file)) {
    return _asked(
      _receive(_socketOf(file), addressOf(bytes) + at, count, 0, 0, 0),
    );
  }
  if (file == 0 && _input != 0) {
    return _readInput(_input, addressOf(bytes) + at, count);
  }
  final handle = _handleOf(file);
  final done = Bytes(4);
  if (file == 0 && _consoleMode(handle, addressOf(done)) != 0) {
    return _readTyped(handle, bytes, at, count);
  }
  final result = _called(
    _readFile(
      handle,
      addressOf(bytes) + at,
      min(count, _mostAtOnce),
      addressOf(done),
      0,
    ),
  );
  if (result == -_brokenPipe) return 0;
  return result < 0 ? result : done.getUint32(0);
}

const _mostAtOnce = 1 << 30;

/// The runtime writes to the standard files, which can be a console.
int _writeWindowsFile(int file, Bytes bytes, int at, int count) {
  if (_isRecord(file)) return _writeRecord(file, bytes, at, count);
  if (_isSocket(file)) {
    return _asked(
      _send(_socketOf(file), addressOf(bytes) + at, count, 0, 0, 0),
    );
  }
  if (file < 3) return _writeBytes(file, addressOf(bytes) + at, count);
  final done = Bytes(4);
  final result = _called(
    _writeFile(
      file,
      addressOf(bytes) + at,
      min(count, _mostAtOnce),
      addressOf(done),
      0,
    ),
  );
  return result < 0 ? result : done.getUint32(0);
}

var _typed = Bytes(0);
var _typedAt = 0;

/// Reads what the user types, which the console gives as text.
int _readTyped(int console, Bytes bytes, int at, int count) {
  if (_typedAt == _typed.length) {
    const most = _typedUnits;
    final text = Bytes(2 * most);
    final done = Bytes(4);
    final result = _called(
      _readConsole(console, addressOf(text), most, addressOf(done), 0),
    );
    if (result < 0) return result;
    final length = done.getUint32(0);
    // Ctrl+Z at the start of a line ends the input.
    if (length == 0 || text.getUint16(0) == _endOfTyped) return 0;
    _typed = _narrow(text, 0, length, _activePage);
    _typedAt = 0;
  }
  final taken = min(count, _typed.length - _typedAt);
  bytes.copy(at, _typed, _typedAt, taken);
  _typedAt += taken;
  return taken;
}

int _seekWindowsFile(int file, int offset, SeekFrom from) {
  final place = Bytes(8);
  final result = _called(
    _setFilePointer(_handleOf(file), offset, addressOf(place), from.index),
  );
  return result < 0 ? result : place.getInt64(0);
}

int _truncateWindowsFile(int file, int length) {
  const endOfFile = 6;
  final end = Bytes(8)..set64(0, length);
  return _setFileInformation(file, endOfFile, addressOf(end), 8) == 0
      ? -_failureCode()
      : 0;
}

int _lockWindowsFile(
  int file,
  LockKind kind,
  int start,
  int length, {
  required bool waits,
}) {
  const failsAtOnce = 1;
  const isExclusive = 2;
  const isLocked = 33;
  // An `OVERLAPPED` has the start after two words.
  final place = Bytes(32)..set64(16, start);
  final size = length == 0 ? 0x7fffffffffffffff - start : length;
  final (low, high) = (size & 0xffffffff, size >> 32);
  final result = kind == .none
      ? _unlockFile(file, 0, low, high, addressOf(place))
      : _lockFile(
          file,
          (waits ? 0 : failsAtOnce) | (kind == .exclusive ? isExclusive : 0),
          0,
          low,
          high,
          addressOf(place),
        );
  if (result != 0) return 0;
  final code = _failureCode();
  return -(code == isLocked ? ErrorCode.again : code);
}

/// Copies what is left of [source] to [target].
int _copyRest(int source, int target) {
  final block = Bytes(1 << 16);
  while (true) {
    final count = readFile(source, block, 0, block.length);
    if (count <= 0) return count;
    final result = writeWholeFile(target, block, 0, count);
    if (result < 0) return result;
  }
}

/// Whether the end of [path] says that Windows can run the file. The C library
/// takes [the same four](https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/stat-functions)
/// for the permission.
bool _namesProgram(Bytes path) {
  // Zero follows the last byte.
  final at = path.length - 5;
  if (at < 0) return false;
  const lowerCase = 0x20202020;
  return switch (path.getUint32(at) | lowerCase) {
    0x6578652e || 0x6d6f632e || 0x7461622e || 0x646d632e => true,
    _ => false,
  };
}

/// The status of an open file as a `struct stat` of Linux tells it.
Bytes? _windowsStatus(int file) {
  const isReadOnly = 1;
  const isDirectory = 0x10;
  const isLink = 0x400;
  final result = Bytes(FileStatus._size);
  final kind = _fileType(file);
  if (kind != 1) {
    const characters = 0x21b6;
    const pipe = 0x11b6;
    return result..set16(FileStatus._modeAt, kind == 3 ? pipe : characters);
  }
  // A `BY_HANDLE_FILE_INFORMATION`.
  final facts = Bytes(52);
  if (_fileFacts(file, addressOf(facts)) == 0) return null;
  final attributes = facts.getUint32(0);
  var type = attributes & isDirectory != 0 ? 0x4000 : 0x8000;
  if (attributes & isLink != 0) {
    const byTag = 9;
    final tag = Bytes(8);
    _fileInformation(file, byTag, addressOf(tag), 8);
    type = switch (tag.getUint32(4)) {
      0xa000000c || 0xa0000003 => 0xa000,
      0x80000023 => 0xc000,
      _ => type,
    };
  }
  final rights = attributes & isReadOnly != 0 ? 0x124 : 0x1b6;
  int joined(int high, int low) =>
      facts.getUint32(high) << 32 | facts.getUint32(low);
  result
    ..set64(0, facts.getUint32(28))
    ..set64(8, joined(44, 48))
    ..set16(FileStatus._modeAt, type | rights | (type == 0x4000 ? 0x49 : 0))
    ..set64(48, joined(32, 36));
  // Windows tells no change of the attributes, only when the file was made.
  for (final (to, from) in const [(72, 12), (88, 20), (104, 4)]) {
    final ticks = joined(from + 4, from) - _ticksBefore1970;
    result
      ..set64(to, ticks ~/ _ticksPerSecond)
      ..set32(to + 8, ticks % _ticksPerSecond * 100);
  }
  return result;
}

// Windows counts 100 nanoseconds from the start of 1601.
const _ticksPerSecond = 10000000;
const _ticksBefore1970 = 11644473600 * _ticksPerSecond;

int _setWindowsTimes(Bytes path, int? accessed, int? modified) {
  const writesAttributes = 0x100;
  final file = _openPlace(path, writesAttributes);
  if (file < 0) return file;
  final times = Bytes(16)
    ..set64(0, (accessed ?? 0) * 10 + _ticksBefore1970)
    ..set64(8, (modified ?? 0) * 10 + _ticksBefore1970);
  final result = _called(
    _setFileTime(
      file,
      0,
      accessed == null ? 0 : addressOf(times),
      modified == null ? 0 : addressOf(times) + 8,
    ),
  );
  closeFile(file);
  return result;
}

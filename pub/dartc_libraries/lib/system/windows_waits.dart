part of 'system.dart';

// A file of Windows is one of the three standard ones, a handle that waits by
// itself, or the address of a record with a mark. A record is for what the
// program waits for elsewhere: it has an event that is set once the file is
// ready. Handles are multiples of four.
const _recordMark = 1;

// The words of a record: the event, the completion port that hears of it or
// zero, the token there, a registered wait, what the record is for, its kind,
// whether an operation goes on, the memory that this uses, the number of the
// port and the operation.
const _recordPort = 8;
const _recordToken = 16;
const _recordWait = 24;
const _recordObject = 32;
const _recordKind = 40;
const _recordBusy = 48;
const _recordHeld = 56;
const _recordNumber = 64;
const _operation = 72;
const _recordBytes = 104;

/// Set by [wake] alone.
const _wakeKind = 0;
const _readerKind = 1;
const _writerKind = 2;

/// Something else sets its event.
const _eventKind = 3;

/// Another thread reads the standard input.
const _inputKind = 4;

/// A directory, alone or with those within, whose changes the system tells.
const _directoryKind = 5;
const _treeKind = 6;

/// Another thread asks for names and sets its event.
const _questionKind = 7;

const _isPending = 997;
const _forever = 0xffffffff;
const _heldBytes = 1 << 16;

/// Records of closed files.
final _records = <int>[];

/// A file that waits for [object], which is its own event unless [event] is
/// given.
int _openRecord(int kind, int object, [int? event]) {
  final record = _records.isEmpty
      ? keepMailboxMemory(_recordBytes)
      : _records.removeLast();
  store64(record, event ?? object);
  store64(record + _recordObject, object);
  store64(record + _recordKind, kind);
  store64(record + _operation + 24, event ?? object);
  return record | _recordMark;
}

bool _isRecord(int file) => file > 2 && file & 3 == _recordMark;

int _recordOf(int file) => file - _recordMark;

/// What to wait for to use [file], or zero if that waits itself.
int _recordFor(int file) => _isRecord(file)
    ? _recordOf(file)
    : file == 0
    ? _openInput()
    : 0;

/// An event that stays set until it is cleared.
int _newEvent() => _createEvent(0, 1, 0, 0);

(int, int) _openWindowsWait() {
  final file = _openRecord(_wakeKind, _newEvent());
  return (file, file);
}

/// Any thread can call this. The event comes first, since whoever waits stores
/// its port before it looks at the event.
void _wakeRecord(int file) {
  final record = _recordOf(file);
  _setEvent(loadInt64(record));
  if (loadInt64(record + _recordPort) != 0) _tellPort(record, 0);
}

void _clearRecord(int file) {
  final event = loadInt64(_recordOf(file));
  _waitForObject(event, _forever);
  _resetEvent(event);
}

/// Makes a pipe whose ends do not wait themselves, unless one is for another
/// program.
(int, int) _makeWindowsPipe({
  required bool givesReader,
  required bool givesWriter,
}) {
  const inbound = 1;
  const readsAttributes = 0x80;
  final name = Bytes(16);
  fillRandom(name);
  final path = _wide(
    toCString(
      '\\\\.\\pipe\\dartc-${name.getInt64(0).toRadixString(16)}'
      '${name.getInt64(8).toRadixString(16)}',
    ),
  );
  const isAlone = 0x80000;
  const refusesRemote = 8;
  const overlapped = 0x40000000;
  final reader = _createNamedPipe(
    addressOf(path),
    inbound | isAlone | (givesReader ? 0 : overlapped),
    refusesRemote,
    1,
    _heldBytes,
    _heldBytes,
    0,
    0,
  );
  if (reader == -1) return _failedPipe();
  final writer = _createFile(
    addressOf(path),
    _writeAccess | readsAttributes,
    0,
    0,
    _openExisting,
    givesWriter ? 0 : overlapped,
    0,
  );
  if (writer == -1) {
    final failed = _failedPipe();
    _closeHandle(reader);
    return failed;
  }
  return (
    givesReader ? reader : _openRecord(_readerKind, reader, _newEvent()),
    givesWriter ? writer : _openRecord(_writerKind, writer, _newEvent()),
  );
}

(int, int) _failedPipe() {
  final result = -_failureCode();
  return (result, result);
}

/// Starts what sets the event of [record] once it is ready.
void _beginWait(int record) {
  final kind = loadInt64(record + _recordKind);
  if (kind == _wakeKind ||
      kind == _eventKind ||
      kind == _questionKind ||
      loadInt64(record + _recordBusy) != 0) {
    return;
  }
  if (kind == _inputKind) return _beginInput(record);
  if (kind >= _directoryKind) return _askRecord(record);
  if (kind == _readerKind) {
    // A read of nothing ends when there is something.
    final result = _called(
      _readFile(
        loadInt64(record + _recordObject),
        record,
        0,
        0,
        record + _operation,
      ),
    );
    if (result > 0) return;
    if (result == -_isPending) return store64(record + _recordBusy, 1);
  }
  _setEvent(loadInt64(record));
}

/// Whether [record] is ready now.
bool _isReady(int record) => _waitForObject(loadInt64(record), 0) == 0;

int _readRecord(int file, Bytes bytes, int at, int count) {
  final record = _recordOf(file);
  if (loadInt64(record + _recordKind) >= _directoryKind) {
    return _takeChanges(record, bytes, at, count);
  }
  if (loadInt64(record + _recordBusy) != 0) {
    if (!_isReady(record)) return -ErrorCode.again;
    store64(record + _recordBusy, 0);
  }
  final pipe = loadInt64(record + _recordObject);
  final available = Bytes(4);
  final result = _called(_peekPipe(pipe, 0, 0, 0, addressOf(available), 0));
  if (result < 0) return result == -_brokenPipe ? 0 : result;
  final size = min(count, available.getUint32(0));
  if (size == 0) return -ErrorCode.again;
  _readFile(pipe, addressOf(bytes) + at, size, 0, record + _operation);
  return _finishOperation(record);
}

/// Waits for the end of the operation of [record] and gives how many bytes it
/// moved.
int _finishOperation(int record) {
  final done = Bytes(4);
  final result = _called(
    _overlappedResult(
      loadInt64(record + _recordObject),
      record + _operation,
      addressOf(done),
      1,
    ),
  );
  return result < 0 ? result : done.getUint32(0);
}

/// Memory for the operations of [record], which lasts until it is closed.
int _heldBy(int record) {
  if (loadInt64(record + _recordHeld) == 0) {
    store64(record + _recordHeld, mapMemory(_heldBytes));
  }
  return loadInt64(record + _recordHeld);
}

/// Writes a copy, since a write goes on when this returns. That gives
/// [ErrorCode.again], and the same bytes again learn how it ended.
int _writeRecord(int file, Bytes bytes, int at, int count) {
  final record = _recordOf(file);
  if (loadInt64(record + _recordBusy) != 0) {
    if (!_isReady(record)) return -ErrorCode.again;
    store64(record + _recordBusy, 0);
    return _finishOperation(record);
  }
  final held = _heldBy(record);
  final size = min(count, _heldBytes);
  Bytes.at(held, _heldBytes).copy(0, bytes, at, size);
  final result = _called(
    _writeFile(
      loadInt64(record + _recordObject),
      held,
      size,
      0,
      record + _operation,
    ),
  );
  if (result != -_isPending) return result < 0 ? result : size;
  store64(record + _recordBusy, 1);
  return -ErrorCode.again;
}

/// Ends what [record] waits for and closes that, without any object.
int _releaseRecord(int record) {
  _disarmRecord(record);
  final object = loadInt64(record + _recordObject);
  if (loadInt64(record + _recordKind) == _questionKind) {
    return _WindowsQuery._leave(object);
  }
  if (loadInt64(record + _recordBusy) > 0) {
    _cancelOperation(object, record + _operation);
    _overlappedResult(object, record + _operation, record + _recordBusy, 1);
  }
  final event = loadInt64(record);
  if (event != object) _closeHandle(event);
  final held = loadInt64(record + _recordHeld);
  if (held != 0) unmapMemory(held, _heldBytes);
  return _called(_closeHandle(object));
}

void _reuseRecord(int record) {
  for (var at = 0; at < _recordBytes; at += 8) {
    store64(record + at, 0);
  }
  _records.add(record);
}

/// Waits for one of [files], each of which is a record or waits by itself, or
/// for a socket alone, and gives which are ready.
List<bool> _waitForRecords(
  List<int> files, {
  required bool forWriting,
  required int most,
}) {
  if (files case [final file] when _isSocket(file)) {
    return [_pollSocket(file, forWriting: forWriting, most: most)];
  }
  final events = Bytes(8 * files.length);
  final records = [for (final file in files) _recordFor(file)];
  for (final (i, record) in records.indexed) {
    if (record == 0) return List.filled(files.length, true);
    _beginWait(record);
    events.set64(8 * i, loadInt64(record));
  }
  _waitForObjects(files.length, addressOf(events), 0, _millisecondsOf(most));
  return records.map(_isReady).toList();
}

/// Milliseconds for a wait, of which a part counts as a whole.
int _millisecondsOf(int nanoseconds) => nanoseconds < 0
    ? _forever
    : min((nanoseconds + 999999) ~/ 1000000, _forever - 1);

/// Lets the port of [record] hear once when that is ready.
void _armRecord(int record) {
  _beginWait(record);
  if (loadInt64(record + _recordKind) == _wakeKind) {
    if (_isReady(record)) _tellPort(record, 0);
    return;
  }
  const once = 8;
  _registerWait(
    record + _recordWait,
    loadInt64(record),
    _tellPortCode,
    record,
    _forever,
    once,
  );
}

/// Ends the wait, and waits for a call of [_tellPort] that goes on.
void _disarmRecord(int record) {
  final wait = loadInt64(record + _recordWait);
  if (wait == 0) return;
  const untilCallsEnd = -1;
  _unregisterWait(wait, untilCallsEnd);
  store64(record + _recordWait, 0);
}

final _tellPortCode = codeForThreads<Void Function(IntPtr, Int32)>(_tellPort);

/// Another thread can call this when the port is closed already and Windows has
/// given its handle to that of another isolate. Only the number tells.
void _tellPort(int record, int _) {
  _postEvent(
    loadInt64(record + _recordPort),
    0,
    record,
    loadInt64(record + _recordNumber),
  );
}

/// The number that no other port of the program ever has.
var _portNumber = 0;

int get _lastPortNumber => sharedWord() + 64;

int _openPort() {
  while (true) {
    final last = loadInt64(_lastPortNumber);
    if (compareExchange(_lastPortNumber, last, last + 1) != last) continue;
    _portNumber = last + 1;
    return _createPort(-1, 0, 0, 1);
  }
}

/// Changes what [port] tells of [file]. False if it cannot tell anything.
bool _changePort(
  int port,
  int file,
  int token, {
  required bool forReading,
  required bool forWriting,
}) {
  if (_isSocket(file)) {
    return _watchSocket(
      port,
      file,
      token,
      forReading: forReading,
      forWriting: forWriting,
    );
  }
  final isWatched = forReading || forWriting;
  final record = _recordFor(file);
  if (record == 0) return false;
  _disarmRecord(record);
  store64(record + _recordToken, token);
  store64(record + _recordNumber, _portNumber);
  store64(record + _recordPort, isWatched ? port : 0);
  if (isWatched) _armRecord(record);
  return true;
}

/// Takes the events of a completion port. Each has the address of a record or
/// the number of a socket, which is odd.
final class _PortEvents(final int _most) {
  static const _size = 32;
  late final _bytes = Bytes(_most * _size);

  /// The records of the last events. What they are ready for may last, but a
  /// port tells it once.
  final _told = <int>[];

  int wait(int port, int nanoseconds) {
    for (final record in _told) {
      if (loadInt64(record + _recordPort) == 0) continue;
      _disarmRecord(record);
      _armRecord(record);
    }
    _told.clear();
    final count = Bytes(4);
    final result = _takeEvents(
      port,
      addressOf(_bytes),
      _most,
      addressOf(count),
      _millisecondsOf(nanoseconds),
      0,
    );
    return result == 0 ? 0 : count.getUint32(0);
  }

  /// An event may be from before the last change of its record, or for a port
  /// that had this handle before.
  (int, bool, bool) at(int index) {
    final record = _bytes.getInt64(index * _size);
    if (record.isOdd) {
      return _socketEvent(record, _bytes.getUint32(index * _size + 24));
    }
    if (_bytes.getInt64(index * _size + 8) != _portNumber) {
      return (0, false, false);
    }
    final isReady = loadInt64(record + _recordPort) != 0 && _isReady(record);
    if (isReady) _told.add(record);
    final writes = loadInt64(record + _recordKind) == _writerKind;
    return (
      loadInt64(record + _recordToken),
      isReady && !writes,
      isReady && writes,
    );
  }
}

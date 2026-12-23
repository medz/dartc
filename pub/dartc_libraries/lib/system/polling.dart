part of 'system.dart';

/// A new queue of events, which ends with the program.
int openPoller() => isDarwin
    ? _checked(_kqueue())
    : isWindows
    ? _openPort()
    : systemCall(_Call.makePoller, OpenFlags.closeOnExec);

/// Changes what [queue] waits for at [file]. Its events carry [token]. False
/// if the system cannot wait for such a file.
bool changePoller(
  int queue,
  int file,
  int token, {
  required bool wasReading,
  required bool wasWriting,
  required bool forReading,
  required bool forWriting,
}) {
  if (isWindows) {
    return _changePort(
      queue,
      file,
      token,
      forReading: forReading,
      forWriting: forWriting,
    );
  }
  if (isDarwin) {
    var isWatched = true;
    if (wasReading != forReading) {
      isWatched = _changeFilter(queue, file, _readFilter, token, forReading);
    }
    if (wasWriting != forWriting) {
      isWatched =
          _changeFilter(queue, file, _writeFilter, token, forWriting) &&
          isWatched;
    }
    return isWatched;
  }
  final event = _epollEvent(
    (forReading ? _epollIn | _epollEnd : 0) | (forWriting ? _epollOut : 0),
    token,
  );
  const add = 1;
  const remove = 2;
  const modify = 3;
  final operation = !wasReading && !wasWriting
      ? add
      : forReading || forWriting
      ? modify
      : remove;
  return systemCall(
        _Call.controlPoller,
        queue,
        operation,
        file,
        addressOf(event),
      ) >=
      0;
}

const _readFilter = -1;
const _writeFilter = -2;
const _processFilter = -5;
const _signalFilter = -6;

/// A flag of an event whose file gives nothing more after what it has.
const _endOfFile = 0x8000;

/// Adds or removes one filter of a kqueue. A `struct kevent` has the number of
/// what it is for, the filter, flags, flags of the filter, data and a token.
bool _changeFilter(
  int queue,
  int id,
  int filter,
  int token,
  bool isAdded, [
  int filterFlags = 0,
]) {
  const add = 1;
  const remove = 2;
  final change = Bytes(32)
    ..set64(0, id)
    ..set16(8, filter)
    ..set16(10, isAdded ? add : remove)
    ..set32(12, filterFlags)
    ..set64(24, token);
  return _checked(_kevent(queue, addressOf(change), 1, 0, 0, 0)) >= 0;
}

const _epollIn = 1;
const _epollOut = 4;
const _epollError = 8;
const _epollHangUp = 16;
const _epollEnd = 0x2000;

/// On x64 the kernel leaves out the padding of a `struct epoll_event`.
int get _epollEventSize => isArm64 ? 16 : 12;

Bytes _epollEvent(int events, int token) => Bytes(16)
  ..set32(0, events)
  ..set64(_epollEventSize - 8, token);

/// Room for [_most] events at a time.
final class PollerEvents(final int _most) {
  late final _bytes = Bytes(_most * 32);
  late final _ofPort = _PortEvents(_most);

  /// Waits for the first event, but no longer than [nanoseconds] unless it is
  /// negative. Gives the number of events that came.
  int wait(int queue, int nanoseconds) {
    if (isWindows) return _ofPort.wait(queue, nanoseconds);
    final int count;
    if (isDarwin) {
      final time = Bytes(16);
      if (nanoseconds >= 0) {
        time
          ..set64(0, nanoseconds ~/ 1000000000)
          ..set64(8, nanoseconds % 1000000000);
      }
      count = _kevent(
        queue,
        0,
        0,
        addressOf(_bytes),
        _most,
        nanoseconds < 0 ? 0 : addressOf(time),
      );
    } else {
      // Milliseconds, of which a part counts as a whole.
      final left = nanoseconds < 0 ? -1 : (nanoseconds + 999999) ~/ 1000000;
      count = systemCall(
        _Call.waitPoller,
        queue,
        addressOf(_bytes),
        _most,
        left < 0x7fffffff ? left : 0x7fffffff,
      );
    }
    // A signal ends the wait without an event.
    return count < 0 ? 0 : count;
  }

  /// The token of an event, whether its file can be read and written, and
  /// whether the reads may come to an end or an error.
  (int, bool, bool, bool) at(int index) {
    if (isWindows) {
      final (token, reads, writes) = _ofPort.at(index);
      return (token, reads, writes, true);
    }
    if (isDarwin) {
      final at = index * 32;
      final filter = _bytes.getInt16(at + 8);
      return (
        _bytes.getInt64(at + 24),
        filter != _writeFilter,
        filter == _writeFilter,
        _bytes.getUint16(at + 10) & _endOfFile != 0,
      );
    }
    final at = index * _epollEventSize;
    final events = _bytes.getUint32(at);
    final isOver = events & (_epollError | _epollHangUp) != 0;
    return (
      _bytes.getInt64(at + _epollEventSize - 8),
      isOver || events & _epollIn != 0,
      isOver || events & _epollOut != 0,
      isOver || events & _epollEnd != 0,
    );
  }
}

/// What Linux tells about changes of files, as constants of `sys/inotify.h`.
abstract final class Notice() {
  static const int modified = 0x2;
  static const int attributes = 0x4;
  static const int movedFrom = 0x40;
  static const int movedTo = 0x80;
  static const int created = 0x100;
  static const int deleted = 0x200;
  static const int deletedSelf = 0x400;
  static const int movedSelf = 0x800;
  static const int _all = 0xfc6;

  /// What else a notice says.
  static const int isDirectory = 0x40000000;
}

/// A descriptor of Linux that tells of every [Notice] for [path].
int openNotifier(Bytes path) {
  final file = systemCall(
    _Call.makeNotifier,
    OpenFlags.closeOnExec | OpenFlags.nonBlocking,
  );
  if (file < 0) return file;
  final result = systemCall(
    _Call.addNotice,
    file,
    addressOf(path),
    Notice._all,
  );
  if (result >= 0) return file;
  closeFile(file);
  return result;
}

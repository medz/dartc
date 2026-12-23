part of 'system.dart';

const _socketMark = 2;

bool _isSocket(int file) => file > 2 && file & 3 == _socketMark;

int _socketOf(int file) => file - _socketMark;

/// The outcome of a call of Winsock that gives -1 if it fails.
int _asked(int result) => result == -1 ? -_lastError() : result;

/// The outcome of the start of Winsock, which each isolate needs once.
final int _winsock = () {
  const version = 0x202;
  return -_startWinsock(version, addressOf(Bytes(408)));
}();

int _openWindowsSocket(AddressFamily family, SocketKind kind) {
  if (_winsock < 0) return _winsock;
  final file = _adoptSocket(
    _newSocket(family.code, kind.index + 1, 0, 0, 0, _socketFlags),
  );
  if (kind == .datagram && file >= 0) {
    // Otherwise a message that nobody took fails the next call.
    const tellsRefusals = 0x9800000c;
    _controlSocket(
      _socketOf(file),
      tellsRefusals,
      addressOf(Bytes(4)),
      4,
      0,
      0,
      addressOf(Bytes(4)),
      0,
      0,
    );
  }
  return file;
}

/// Overlapped, and not for new processes.
const _socketFlags = 0x81;

/// A file for a new socket or an error.
int _adoptSocket(int socket) {
  if (socket == -1) return -_lastError();
  const waitsNever = 0x8004667e;
  _setSocketMode(socket, waitsNever, addressOf(Bytes(4)..set32(0, 1)));
  return socket | _socketMark;
}

int _connectWindows(int file, SocketAddress address) {
  final bytes = address._encode();
  final result = _asked(
    _connectSocket(_socketOf(file), addressOf(bytes), address._size),
  );
  return result == -ErrorCode.again ? -ErrorCode.inProgress : result;
}

/// Another socket for the same connection.
int _duplicateWindows(int file) {
  final description = Bytes(628);
  final result = _asked(
    _describeSocket(
      _socketOf(file),
      _currentProcessId(),
      addressOf(description),
    ),
  );
  if (result != 0) return -_lastError();
  return _adoptSocket(
    _newSocket(-1, -1, -1, addressOf(description), 0, _socketFlags),
  );
}

/// The part of a message that finds room, as elsewhere.
int _receivedFrom(int file, Bytes bytes, int flags, int address, int size) {
  final result = _asked(
    _receive(
      _socketOf(file),
      addressOf(bytes),
      bytes.length,
      flags,
      address,
      size,
    ),
  );
  const tooLong = 10040;
  return result == -tooLong ? bytes.length : result;
}

int _closeWindowsSocket(int file) {
  _tokens.remove(_serials.remove(file));
  return _asked(_closeSocket(_socketOf(file)));
}

/// Waits until [file] can be read or written.
bool _pollSocket(int file, {required bool forWriting, required int most}) {
  const input = 0x300;
  const output = 0x10;
  final entry = Bytes(16)
    ..set64(0, _socketOf(file))
    ..set16(8, forWriting ? output : input);
  // The longest wait of this call has 31 bits.
  final left = most < 0 ? -1 : min(_millisecondsOf(most), 0x7fffffff);
  return _pollSockets(addressOf(entry), 1, left) > 0;
}

// A port tells the number of a socket there, which stays until the socket is
// closed. That leads to the token as long as someone waits.
final _serials = <int, int>{};
final _tokens = <int, int>{};
var _lastSerial = 0;

const _readableEvent = 1;
const _writableEvent = 2;
const _hangUpEvent = 4;
const _failedEvent = 0x40;

/// Lets [port] tell again and again what [file] is ready for.
bool _watchSocket(
  int port,
  int file,
  int token, {
  required bool forReading,
  required bool forWriting,
}) {
  final isWatched = forReading || forWriting;
  final serial = _serials[file] ??= ++_lastSerial;
  if (isWatched) {
    _tokens[serial] = token;
  } else {
    _tokens.remove(serial);
  }
  const starts = 1;
  const pauses = 2;
  const lasting = 2;
  const byLevel = 4;
  final registration = Bytes(24)
    ..set64(0, _socketOf(file))
    ..set64(8, serial << 1 | 1)
    ..set16(
      16,
      (forReading ? _readableEvent | _hangUpEvent : 0) |
          (forWriting ? _writableEvent : 0),
    )
    ..set8(18, isWatched ? starts : pauses)
    ..set8(19, lasting | byLevel);
  final result = _registerSockets(port, 1, addressOf(registration), 0, 0, 0, 0);
  return result == 0 && registration.getUint32(20) == 0;
}

/// What the port tells about the socket with the number in [key].
(int, bool, bool) _socketEvent(int key, int events) {
  final token = _tokens[key >> 1];
  if (token == null) return (0, false, false);
  final isOver = events & (_hangUpEvent | _failedEvent) != 0;
  return (
    token,
    isOver || events & _readableEvent != 0,
    isOver || events & _writableEvent != 0,
  );
}

part of 'system.dart';

/// The kinds of addresses, in the order of `InternetAddressType`.
enum AddressFamily() {
  ipv4,
  ipv6,
  unix;

  int get code => switch (this) {
    .ipv4 => 2,
    .ipv6 when isWindows => 23,
    .ipv6 => isDarwin ? 30 : 10,
    .unix => 1,
  };
}

/// One end of a connection.
final class const SocketAddress(
  final AddressFamily family,

  /// The address in the order of the network, or a path.
  final Bytes address,
  final int port, {

  /// The number of the interface that an address of a link belongs to.
  final int scope = 0,
}) {
  static const _most = 128;

  int get _size => switch (family) {
    .ipv4 => 16,
    .ipv6 => 28,
    .unix => 3 + address.length,
  };

  /// The `struct sockaddr`.
  Bytes _encode() {
    final bytes = Bytes(max(_size, 16));
    if (isDarwin) {
      bytes
        ..set8(0, _size)
        ..set8(1, family.code);
    } else {
      bytes.set16(0, family.code);
    }
    final start = _start(family);
    bytes.copy(start, address, 0, address.length);
    if (family == .unix) return bytes;
    bytes
      ..set8(2, port >> 8)
      ..set8(3, port);
    if (family == .ipv6) bytes.set32(24, scope);
    return bytes;
  }

  static int _start(AddressFamily family) => switch (family) {
    .ipv4 => 4,
    .ipv6 => 8,
    .unix => 2,
  };

  /// The address at [at] in [bytes], where the system wrote [length] bytes. A
  /// socket without a name has an empty path.
  static SocketAddress _decode(Bytes bytes, int at, int length) {
    final code = isDarwin ? bytes.getUint8(at + 1) : bytes.getUint16(at);
    final family = AddressFamily.values.firstWhere(
      (family) => family.code == code,
      orElse: () => .unix,
    );
    final start = at + _start(family);
    var size = switch (family) {
      .ipv4 => 4,
      .ipv6 => 16,
      .unix => max(0, at + length - start),
    };
    if (family == .unix) {
      for (var i = 0; i < size; i++) {
        if (bytes.getUint8(start + i) == 0) size = i;
      }
    }
    return SocketAddress(
      family,
      Bytes(size)..copy(0, bytes, start, size),
      family == .unix
          ? 0
          : bytes.getUint8(at + 2) << 8 | bytes.getUint8(at + 3),
      scope: family == .ipv6 ? bytes.getUint32(at + 24) : 0,
    );
  }
}

enum SocketKind() {
  stream,
  datagram,
}

/// Makes a socket that never waits.
int openSocket(AddressFamily family, SocketKind kind) {
  if (isWindows) return _own(_openWindowsSocket(family, kind));
  final type = kind.index + 1;
  if (!isDarwin) {
    return _own(
      systemCall(
        _Call.socket,
        family.code,
        type | OpenFlags.nonBlocking | OpenFlags.closeOnExec,
        0,
      ),
    );
  }
  final socket = _own(_checked(_socket(family.code, type, 0)));
  return socket < 0 ? socket : _prepareSocket(socket);
}

/// Gives a socket of macOS what those of Linux have from the start.
int _prepareSocket(int socket) {
  const setFlags = 2;
  const noBrokenPipes = 0x1022;
  _control(socket, setFlags, 1);
  setNonBlocking(socket, isNonBlocking: true);
  setSocketNumber(socket, SocketLevel.socket, noBrokenPipes, 1);
  return socket;
}

int connectSocket(int socket, SocketAddress address) {
  if (isWindows) return _connectWindows(socket, address);
  final bytes = address._encode();
  return isDarwin
      ? _checked(_connect(socket, addressOf(bytes), address._size))
      : systemCall(_Call.connect, socket, addressOf(bytes), address._size);
}

int bindSocket(int socket, SocketAddress address) {
  final bytes = address._encode();
  return isDarwin
      ? _checked(_bind(socket, addressOf(bytes), address._size))
      : isWindows
      ? _asked(_bindSocket(_socketOf(socket), addressOf(bytes), address._size))
      : systemCall(_Call.bind, socket, addressOf(bytes), address._size);
}

int listenSocket(int socket, int backlog) => isDarwin
    ? _checked(_listen(socket, backlog))
    : isWindows
    ? _asked(_listenSocket(_socketOf(socket), backlog))
    : systemCall(_Call.listen, socket, backlog);

/// Takes a connection that waits.
int acceptSocket(int socket) => _own(
  _retried(() {
    if (isWindows) return _adoptSocket(_acceptSocket(_socketOf(socket), 0, 0));
    if (!isDarwin) {
      final flags = OpenFlags.nonBlocking | OpenFlags.closeOnExec;
      return systemCall(_Call.accept, socket, 0, 0, flags);
    }
    final accepted = _checked(_accept(socket, 0, 0));
    return accepted < 0 ? accepted : _prepareSocket(accepted);
  }),
);

int duplicateSocket(int socket) {
  if (isWindows) return _own(_duplicateWindows(socket));
  final duplicateWithClose = isDarwin ? 67 : 1030;
  return _own(_control(socket, duplicateWithClose, 0));
}

SocketAddress? localAddress(int socket) => _addressOf(
  (address, size) => isDarwin
      ? _checked(_getsockname(socket, address, size))
      : isWindows
      ? _asked(_socketName(_socketOf(socket), address, size))
      : systemCall(_Call.socketName, socket, address, size),
);

SocketAddress? remoteAddress(int socket) => _addressOf(
  (address, size) => isDarwin
      ? _checked(_getpeername(socket, address, size))
      : isWindows
      ? _asked(_peerName(_socketOf(socket), address, size))
      : systemCall(_Call.peerName, socket, address, size),
);

/// Whether an attempt to connect is known to be over, so that [takeSocketError]
/// tells how it ended. One that failed may only show in a queue.
///
/// Windows names the other side as soon as an attempt begins, so there the
/// socket has to be one that can be written.
bool isConnectOver(int socket) => isWindows
    ? _pollSocket(socket, forWriting: true, most: 0)
    : remoteAddress(socket) != null;

/// The address that [ask] writes to a place, with its size at another.
SocketAddress? _addressOf(int Function(int address, int size) ask) {
  const most = SocketAddress._most;
  final bytes = Bytes(most + 4)..set32(most, most);
  final place = addressOf(bytes);
  if (ask(place, place + most) < 0) return null;
  return SocketAddress._decode(bytes, 0, bytes.getInt32(most));
}

/// Ends the directions of a socket.
int shutdownSocket(int socket, {required bool reads, required bool writes}) {
  final how = reads ? (writes ? 2 : 0) : 1;
  return isDarwin
      ? _checked(_shutdown(socket, how))
      : isWindows
      ? _asked(_shutdownSocket(_socketOf(socket), how))
      : systemCall(_Call.shutdown, socket, how);
}

/// Windows has the numbers that macOS has.
bool get _isBsd => isDarwin || isWindows;

/// The levels of the options of a socket.
abstract final class SocketLevel() {
  static int get socket => _isBsd ? 0xffff : 1;
  static const ipv4 = 0;
  static const tcp = 6;
  static const udp = 17;
  static const ipv6 = 41;
}

/// The options that the libraries use themselves.
abstract final class SocketOptionCode() {
  static const noDelay = 1;
  static int get error => _isBsd ? 0x1007 : 4;
  static int get reuseAddress => _isBsd ? 4 : 2;

  /// Only Windows has it, where the other one takes a port from its owner.
  static const exclusiveAddress = ~4;
  static int get reusePort => _isBsd ? 0x200 : 15;
  static int get broadcast => _isBsd ? 0x20 : 6;
  static int get onlyIpv6 => _isBsd ? 27 : 26;
  static int get hops => _isBsd ? 4 : 2;
  static int get ipv6Hops => _isBsd ? 4 : 16;
  static int get multicastInterface => _isBsd ? 9 : 32;
  static int get multicastHops => _isBsd ? 10 : 33;
  static int get multicastLoop => _isBsd ? 11 : 34;
  static int get join => _isBsd ? 12 : 35;
  static int get leave => _isBsd ? 13 : 36;
  static int get ipv6MulticastInterface => _isBsd ? 9 : 17;
  static int get ipv6MulticastHops => _isBsd ? 10 : 18;
  static int get ipv6MulticastLoop => _isBsd ? 11 : 19;
  static int get ipv6Join => _isBsd ? 12 : 20;
  static int get ipv6Leave => _isBsd ? 13 : 21;
}

int setSocketOption(
  int socket,
  int level,
  int option,
  Bytes value,
  int at,
  int size,
) => isDarwin
    ? _checked(_setsockopt(socket, level, option, addressOf(value) + at, size))
    : isWindows
    ? _asked(
        _setOption(
          _socketOf(socket),
          level,
          option,
          addressOf(value) + at,
          size,
        ),
      )
    : systemCall(
        _Call.setSocketOption,
        socket,
        level,
        option,
        addressOf(value) + at,
        size,
      );

int setSocketNumber(int socket, int level, int option, int value) =>
    setSocketOption(socket, level, option, Bytes(4)..set32(0, value), 0, 4);

/// Reads an option to [value], or gives an error.
int getSocketOption(int socket, int level, int option, Bytes value) {
  final length = value.length;
  final bytes = Bytes(length + 4)
    ..copy(0, value, 0, length)
    ..set32(length, length);
  final place = addressOf(bytes);
  final result = isDarwin
      ? _checked(_getsockopt(socket, level, option, place, place + length))
      : isWindows
      ? _asked(
          _getOption(_socketOf(socket), level, option, place, place + length),
        )
      : systemCall(
          _Call.getSocketOption,
          socket,
          level,
          option,
          place,
          place + length,
        );
  if (result >= 0) value.copy(0, bytes, 0, length);
  return result;
}

/// The number of an option, or an error.
int getSocketNumber(int socket, int level, int option) {
  final value = Bytes(4);
  final result = getSocketOption(socket, level, option, value);
  return result < 0 ? result : value.getInt32(0);
}

/// The error that ended a connection or an attempt to connect, or 0.
int takeSocketError(int socket) {
  final error = getSocketNumber(
    socket,
    SocketLevel.socket,
    SocketOptionCode.error,
  );
  return error < 0 ? -error : error;
}

/// How many bytes wait to be read.
int availableBytes(int socket) {
  final request = _isBsd ? 0x4004667f : 0x541b;
  final count = Bytes(4);
  final result = isDarwin
      ? _checked(_ioctl(socket, request, addressOf(count)))
      : isWindows
      ? _asked(_setSocketMode(_socketOf(socket), request, addressOf(count)))
      : systemCall(_Call.deviceControl, socket, request, addressOf(count));
  return result < 0 ? 0 : count.getInt32(0);
}

const _peek = 2;

/// No signal if the other side is gone, which macOS has as an option.
const _noSignal = 0x4000;

/// Looks for a byte to read without taking it: 1 if there is one, 0 at the end,
/// or an error.
int peekSocket(int socket) {
  final byte = Bytes(1);
  return _retried(
    () => isDarwin
        ? _checked(_recvfrom(socket, addressOf(byte), 1, _peek, 0, 0))
        : isWindows
        ? _asked(_receive(_socketOf(socket), addressOf(byte), 1, _peek, 0, 0))
        : systemCall(
            _Call.receiveFrom,
            socket,
            addressOf(byte),
            1,
            _peek,
            0,
            0,
          ),
  );
}

/// Writes up to [count] bytes from [at] in [bytes].
int writeSocket(int socket, Bytes bytes, int at, int count) =>
    isDarwin || isWindows
    ? writeFile(socket, bytes, at, count)
    : _retried(
        () => systemCall(
          _Call.sendTo,
          socket,
          addressOf(bytes) + at,
          count,
          _noSignal,
          0,
          0,
        ),
      );

/// Sends one message to [address].
int sendDatagram(
  int socket,
  Bytes bytes,
  int at,
  int count,
  SocketAddress address,
) {
  final target = address._encode();
  return _retried(
    () => isDarwin
        ? _checked(
            _sendto(
              socket,
              addressOf(bytes) + at,
              count,
              0,
              addressOf(target),
              address._size,
            ),
          )
        : isWindows
        ? _asked(
            _send(
              _socketOf(socket),
              addressOf(bytes) + at,
              count,
              0,
              addressOf(target),
              address._size,
            ),
          )
        : systemCall(
            _Call.sendTo,
            socket,
            addressOf(bytes) + at,
            count,
            _noSignal,
            addressOf(target),
            address._size,
          ),
  );
}

/// Reads one message to [bytes]. Gives its size or an error, and where it came
/// from.
(int, SocketAddress?) receiveDatagram(int socket, Bytes bytes) {
  var length = 0;
  final from = _addressOf(
    (address, size) => length = _retried(
      () => isDarwin
          ? _checked(
              _recvfrom(
                socket,
                addressOf(bytes),
                bytes.length,
                0,
                address,
                size,
              ),
            )
          : isWindows
          ? _receivedFrom(socket, bytes, 0, address, size)
          : systemCall(
              _Call.receiveFrom,
              socket,
              addressOf(bytes),
              bytes.length,
              0,
              address,
              size,
            ),
    ),
  );
  return (length, from);
}

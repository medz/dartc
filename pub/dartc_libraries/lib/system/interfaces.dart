part of 'system.dart';

/// An address of an interface that is in use.
final class const InterfaceEntry(
  final String name,
  final int index,
  final SocketAddress address,

  /// The number of bits of the address that all of its network have.
  final int prefixLength,

  /// The address for all of the network, which only IPv4 has.
  final Bytes? broadcast, {
  required final bool isLoopback,
});

const _isUp = 1;
const _hasBroadcast = 2;
const _isLoopback = 8;

/// The addresses of all interfaces.
List<InterfaceEntry> listInterfaces() => isWindows
    ? _windowsInterfaces()
    // The kernel does not tell the apps of Android about links.
    : isDarwin || isMobile
    ? _hostInterfaces()
    : _LinuxInterfaces().read();

/// Asks the C library.
List<InterfaceEntry> _hostInterfaces() {
  final first = Bytes(8);
  if (_getifaddrs(addressOf(first)) < 0) return const [];
  final entries = <InterfaceEntry>[];
  var next = first.getInt64(0);
  while (next != 0) {
    // The next one, the name, flags, the address, its mask and the broadcast.
    final entry = Bytes.at(next, 48);
    next = entry.getInt64(0);
    final flags = entry.getUint32(16);
    final address = _addressAt(entry.getInt64(24));
    if (flags & _isUp == 0 || address == null) continue;
    final name = entry.getInt64(8);
    final mask = entry.getInt64(32);
    final broadcast = flags & _hasBroadcast != 0 && address.family == .ipv4
        ? _addressAt(entry.getInt64(40))
        : null;
    entries.add(
      InterfaceEntry(
        textAt(name),
        _ifNametoindex(name),
        address,
        mask == 0 ? 8 * address.address.length : _maskLength(mask, address),
        broadcast?.address,
        isLoopback: flags & _isLoopback != 0,
      ),
    );
  }
  _freeifaddrs(first.getInt64(0));
  return entries;
}

/// The address at [place], unless it is of another kind.
SocketAddress? _addressAt(int place) {
  if (place == 0) return null;
  final family = isDarwin ? loadUint8(place + 1) : loadUint16(place);
  if (family != AddressFamily.ipv4.code && family != AddressFamily.ipv6.code) {
    return null;
  }
  return SocketAddress._decode(Bytes.at(place, 28), 0, 28);
}

/// How many bits the mask at [place] has, of which Darwin leaves out the zeros
/// at the end.
int _maskLength(int place, SocketAddress address) {
  final start = SocketAddress._start(address.family);
  final whole = start + address.address.length;
  final end = isDarwin ? min(loadUint8(place), whole) : whole;
  var length = 0;
  for (var at = start; at < end; at++) {
    for (var bits = loadUint8(place + at); bits & 0x80 != 0; bits <<= 1) {
      length++;
    }
  }
  return length;
}

/// Asks the kernel through a socket of `AF_NETLINK`.
final class _LinuxInterfaces() {
  static const _requestLinks = 18;
  static const _requestAddresses = 22;
  static const _newLink = 16;
  static const _newAddress = 20;

  final _names = <int, (String, int)>{};
  final _entries = <InterfaceEntry>[];

  List<InterfaceEntry> read() {
    const netlink = 16;
    const raw = 3;
    final socket = systemCall(
      _Call.socket,
      netlink,
      raw | OpenFlags.closeOnExec,
      0,
    );
    if (socket < 0) return const [];
    _ask(socket, _requestLinks);
    _ask(socket, _requestAddresses);
    closeFile(socket);
    return _entries;
  }

  void _ask(int socket, int type) {
    const isRequest = 1;
    const all = 0x300;
    const size = 20;
    final request = Bytes(size)
      ..set32(0, size)
      ..set16(4, type)
      ..set16(6, isRequest | all);
    if (writeFile(socket, request, 0, size) < 0) return;
    final answer = Bytes(65536);
    while (true) {
      final length = readFile(socket, answer, 0, answer.length);
      if (length <= 0 || !_take(answer, length)) return;
    }
  }

  /// Takes the parts of an [answer]. False if it was the last one.
  bool _take(Bytes answer, int length) {
    const header = 16;
    for (var at = 0; at + header <= length;) {
      final size = answer.getInt32(at);
      final end = at + size;
      switch (answer.getUint16(at + 4)) {
        case _newLink:
          _takeLink(answer, at + header, end);
        case _newAddress:
          _takeAddress(answer, at + header, end);
        case _:
          return false;
      }
      at += size + 3 & ~3;
    }
    return true;
  }

  /// Where the data of each attribute is, by its type.
  static Map<int, (int, int)> _attributes(Bytes answer, int start, int end) {
    final result = <int, (int, int)>{};
    for (var at = start; at + 4 <= end;) {
      final size = answer.getUint16(at);
      result[answer.getUint16(at + 2)] = (at + 4, size - 4);
      at += size + 3 & ~3;
    }
    return result;
  }

  void _takeLink(Bytes answer, int at, int end) {
    const nameAttribute = 3;
    final flags = answer.getUint32(at + 8);
    final name = _attributes(answer, at + 16, end)[nameAttribute];
    if (flags & _isUp == 0 || name == null) return;
    final (start, size) = name;
    _names[answer.getInt32(at + 4)] = (
      textOf(answer, start, start + size - 1),
      flags,
    );
  }

  void _takeAddress(Bytes answer, int at, int end) {
    const addressAttribute = 1;
    const localAttribute = 2;
    const broadcastAttribute = 4;
    final index = answer.getInt32(at + 4);
    final link = _names[index];
    if (link == null) return;
    final (name, flags) = link;
    final attributes = _attributes(answer, at + 8, end);
    Bytes? part(int type) => switch (attributes[type]) {
      null => null,
      (final start, final size) => Bytes(size)..copy(0, answer, start, size),
    };
    final isIpv4 = answer.getUint8(at) == AddressFamily.ipv4.code;
    _entries.add(
      InterfaceEntry(
        name,
        index,
        SocketAddress(
          isIpv4 ? .ipv4 : .ipv6,
          // The other end of a direct connection is the plain address.
          (part(localAttribute) ?? part(addressAttribute))!,
          0,
          scope: isIpv4 ? 0 : index,
        ),
        answer.getUint8(at + 1),
        isIpv4 ? part(broadcastAttribute) : null,
        isLoopback: flags & _isLoopback != 0,
      ),
    );
  }
}

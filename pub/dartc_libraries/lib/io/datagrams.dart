part of 'io.dart';

/// A message with where it comes from.
final class Datagram(
  var Uint8List data,
  var InternetAddress address,
  var int port,
);

/// A socket for messages that may get lost.
abstract interface class RawDatagramSocket() extends Stream<RawSocketEvent> {
  /// Whether the stream tells about messages to receive.
  abstract bool readEventsEnabled;

  /// Whether the stream tells once when the socket takes messages.
  abstract bool writeEventsEnabled;

  /// Whether this system gets its own messages for a group.
  abstract bool multicastLoopback;

  /// How many networks a message for a group passes.
  abstract int multicastHops;

  /// Where messages for a group go out, or null if the system chooses.
  @Deprecated(
    'This property is not implemented. Use getRawOption and '
    'setRawOption instead.',
  )
  NetworkInterface? multicastInterface;

  /// Whether messages can go to all of a network of IPv4.
  abstract bool broadcastEnabled;

  /// Takes messages at [host], a name or an [InternetAddress]. With [port] 0
  /// the system chooses one. Only sockets that all [reuseAddress] share one.
  static Future<RawDatagramSocket> bind(
    dynamic host,
    int port, {
    bool reuseAddress = true,
    bool reusePort = false,
    int ttl = 1,
  }) async {
    _checkPort(port);
    RangeError.checkValueInInterval(ttl, 1, 255, 'ttl');
    final address = (await _addressesOf(host)).first;
    final target = (address as _Address)._at(port);
    int checked(int result) => result >= 0
        ? result
        : throw SocketException(
            'Cannot take messages',
            osError: _osError(-result),
            address: address,
            port: port,
          );
    final file = checked(openSocket(target.family, .datagram));
    try {
      final level = SocketLevel.socket;
      if (reuseAddress) {
        checked(setSocketNumber(file, level, SocketOptionCode.reuseAddress, 1));
        // Darwin shares no address without its port.
        if (reusePort || system.isDarwin) {
          checked(setSocketNumber(file, level, SocketOptionCode.reusePort, 1));
        }
      }
      checked(bindSocket(file, target));
      final socket = _RawDatagramSocket(file);
      // Windows tells the family of a socket only once it has an address.
      if (target.family != .unix) {
        checked(
          socket._set(SocketOptionCode.hops, SocketOptionCode.ipv6Hops, ttl),
        );
      }
      return socket;
    } on SocketException {
      closeFile(file);
      rethrow;
    }
  }

  int get port;
  InternetAddress get address;
  void close();

  /// Sends a message. Gives its size, or 0 if the socket takes none now.
  int send(List<int> buffer, InternetAddress address, int port);

  /// The next message, or null if there is none.
  Datagram? receive();

  /// Takes the messages for [group] too.
  void joinMulticast(InternetAddress group, [NetworkInterface? interface]);
  void leaveMulticast(InternetAddress group, [NetworkInterface? interface]);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);
}

final class _RawDatagramSocket(super.file)
    extends _EventSocket
    implements RawDatagramSocket {
  @override
  NetworkInterface? multicastInterface;

  late final bool _isIpv6 = localAddress(_file)?.family == .ipv6;

  int get _level => _isIpv6 ? SocketLevel.ipv6 : SocketLevel.ipv4;

  int _set(int ipv4Option, int ipv6Option, int value) =>
      setSocketNumber(_file, _level, _isIpv6 ? ipv6Option : ipv4Option, value);

  int _get(int ipv4Option, int ipv6Option) => _checkedOption(
    getSocketNumber(_file, _level, _isIpv6 ? ipv6Option : ipv4Option),
  );

  static int _checkedOption(int result) => result < 0
      ? throw SocketException(
          'Cannot use an option',
          osError: _osError(-result),
        )
      : result;

  @override
  bool get multicastLoopback =>
      _get(
        SocketOptionCode.multicastLoop,
        SocketOptionCode.ipv6MulticastLoop,
      ) !=
      0;

  @override
  set multicastLoopback(bool value) => _checkedOption(
    _set(
      SocketOptionCode.multicastLoop,
      SocketOptionCode.ipv6MulticastLoop,
      value ? 1 : 0,
    ),
  );

  @override
  int get multicastHops =>
      _get(SocketOptionCode.multicastHops, SocketOptionCode.ipv6MulticastHops);

  @override
  set multicastHops(int value) => _checkedOption(
    _set(
      SocketOptionCode.multicastHops,
      SocketOptionCode.ipv6MulticastHops,
      value,
    ),
  );

  @override
  bool get broadcastEnabled =>
      _checkedOption(
        getSocketNumber(_file, SocketLevel.socket, SocketOptionCode.broadcast),
      ) !=
      0;

  @override
  set broadcastEnabled(bool value) => _checkedOption(
    setSocketNumber(
      _file,
      SocketLevel.socket,
      SocketOptionCode.broadcast,
      value ? 1 : 0,
    ),
  );

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    _checkPort(port);
    if (_isClosed) return 0;
    final bytes = bytesOf(_bytesFrom(buffer, 0, buffer.length));
    final result = sendDatagram(
      _file,
      bytes,
      0,
      buffer.length,
      (address as _Address)._at(port),
    );
    if (result >= 0) return result;
    if (result != -ErrorCode.again) {
      final error = SocketException(
        'Cannot send a message',
        osError: _osError(-result),
        address: address,
        port: port,
      );
      scheduleMicrotask(() {
        if (!_isClosed) _events.addError(error);
      });
    }
    return 0;
  }

  @override
  Datagram? receive() {
    if (_isClosed) return null;
    final (length, from) = receiveDatagram(_file, _block);
    _wasRead();
    if (length < 0 || from == null) return null;
    return Datagram(_listOf(_block, length), _Address(from), from.port);
  }

  @override
  void joinMulticast(InternetAddress group, [NetworkInterface? interface]) =>
      _changeGroup(
        group,
        interface,
        SocketOptionCode.join,
        SocketOptionCode.ipv6Join,
      );

  @override
  void leaveMulticast(InternetAddress group, [NetworkInterface? interface]) =>
      _changeGroup(
        group,
        interface,
        SocketOptionCode.leave,
        SocketOptionCode.ipv6Leave,
      );

  void _changeGroup(
    InternetAddress group,
    NetworkInterface? interface,
    int ipv4Option,
    int ipv6Option,
  ) {
    final bytes = (group as _Address)._bytes;
    final size = bytes.length;
    if (group.type == .unix) throw ArgumentError.value(group, 'group');
    final isIpv6 = group.type == .IPv6;
    // The group, and then the number of the interface or its address.
    final Bytes request;
    if (isIpv6) {
      request = Bytes(20)..set32(16, interface?.index ?? group._address.scope);
    } else {
      request = Bytes(8);
      final own = interface?.addresses
          .where((address) => address.type == .IPv4)
          .firstOrNull;
      if (own != null) request.copy(4, (own as _Address)._bytes, 0, 4);
    }
    request.copy(0, bytes, 0, size);
    final result = setSocketOption(
      _file,
      isIpv6 ? SocketLevel.ipv6 : SocketLevel.ipv4,
      isIpv6 ? ipv6Option : ipv4Option,
      request,
      0,
      request.length,
    );
    if (result < 0) {
      throw SocketException(
        'Cannot change the groups of a socket',
        osError: _osError(-result),
        address: group,
      );
    }
  }

  @override
  void close() => _end();
}

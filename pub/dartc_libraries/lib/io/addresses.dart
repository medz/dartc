part of 'io.dart';

/// The kind of an [InternetAddress].
final class const InternetAddressType._(
  /// The place in [AddressFamily.values], or -1 for all.
  final int _value,

  /// The name, like `IPv4`.
  final String name,
) {
  static const InternetAddressType IPv4 = ._(0, 'IPv4');
  static const InternetAddressType IPv6 = ._(1, 'IPv6');

  /// Sockets with a path, between programs of one system.
  static const InternetAddressType unix = ._(2, 'Unix');
  static const InternetAddressType any = ._(-1, 'ANY');

  static InternetAddressType _of(AddressFamily family) => switch (family) {
    .ipv4 => IPv4,
    .ipv6 => IPv6,
    .unix => unix,
  };

  @override
  String toString() => 'InternetAddressType: $name';
}

/// An address of the internet, or the path of a socket.
abstract interface class InternetAddress {
  /// The address of this system for itself.
  static InternetAddress get loopbackIPv4 =>
      _Address(parseAddress('127.0.0.1')!);
  static InternetAddress get loopbackIPv6 => _Address(parseAddress('::1')!);

  /// All addresses of this system, for a socket that listens.
  static InternetAddress get anyIPv4 => _Address(parseAddress('0.0.0.0')!);
  static InternetAddress get anyIPv6 => _Address(parseAddress('::')!);

  InternetAddressType get type;

  /// The address in numbers, or the path.
  String get address;

  /// The name that was looked up, or [address].
  String get host;

  /// A copy of the 4 or 16 bytes of the address, or of the path.
  Uint8List get rawAddress;
  bool get isLoopback;

  /// Whether the address is only good on its link.
  bool get isLinkLocal;
  bool get isMulticast;

  /// The address that is written in numbers, or the path if [type] tells so.
  factory(String address, {InternetAddressType? type}) {
    if (type == .unix) {
      final path = utf8.encode(address);
      if (path.isEmpty || path.contains(0)) {
        throw ArgumentError.value(address, 'address', 'Not a path');
      }
      return _Address(
        SocketAddress(
          .unix,
          Bytes(path.length)..copy(0, bytesOf(path), 0, path.length),
          0,
        ),
      );
    }
    final result = tryParse(address);
    if (result == null || type != null && result.type != type) {
      throw ArgumentError.value(address, 'address', 'Not an address');
    }
    return result;
  }

  /// The address with these bytes, whose number tells the type if [type] does
  /// not.
  factory fromRawAddress(Uint8List rawAddress, {InternetAddressType? type}) {
    if (type == .unix) {
      return InternetAddress(utf8.decode(rawAddress), type: type);
    }
    final size = rawAddress.length;
    final found = switch (size) {
      4 => InternetAddressType.IPv4,
      16 => InternetAddressType.IPv6,
      _ => null,
    };
    if (found == null || type != null && type != found) {
      throw ArgumentError.value(rawAddress, 'rawAddress', 'Not an address');
    }
    return _Address(
      SocketAddress(
        AddressFamily.values[found._value],
        Bytes(size)..copy(0, bytesOf(rawAddress), 0, size),
        0,
      ),
    );
  }

  /// Looks up the name of this address.
  Future<InternetAddress> reverse();

  /// Looks up the addresses of [host].
  static Future<List<InternetAddress>> lookup(
    String host, {
    InternetAddressType type = .any,
  }) async {
    final lookup = _Lookup(host, type);
    for (final query in lookup.queries) {
      await _answerOf(query);
    }
    return lookup.result;
  }

  /// The address that is written in numbers, or null.
  static InternetAddress? tryParse(String address) =>
      switch (parseAddress(address)) {
        null => null,
        final parsed => _Address(parsed, null, address),
      };
}

base class _Address(
  /// Its port means nothing.
  final SocketAddress _address, [
  final String? _host,

  /// The numbers as the program wrote them.
  final String? _written,
]) implements InternetAddress {
  Bytes get _bytes => _address.address;

  SocketAddress _at(int port) =>
      SocketAddress(_address.family, _bytes, port, scope: _address.scope);

  @override
  InternetAddressType get type => ._of(_address.family);

  @override
  String get address =>
      _written ??
      switch (_address.family) {
        .unix => _textOf((_bytes, _bytes.length)),
        .ipv4 => _decimal(0),
        .ipv6 =>
          isLinkLocal && _address.scope != 0
              ? '$_groups%${_scopeName ?? _address.scope}'
              : _groups,
      };

  String? get _scopeName => listInterfaces()
      .where((entry) => entry.index == _address.scope)
      .firstOrNull
      ?.name;

  /// The four bytes from [start], as an address of IPv4 is written.
  String _decimal(int start) =>
      [for (var i = 0; i < 4; i++) _bytes.getUint8(start + i)].join('.');

  /// Eight groups of digits, without the longest run of zeros. An address of
  /// IPv4 that a socket for IPv6 meets keeps its own form at the end.
  /// [RFC 5952](https://www.rfc-editor.org/rfc/rfc5952#section-4)
  String get _groups {
    final groups = [
      for (var i = 0; i < 16; i += 2)
        _bytes.getUint8(i) << 8 | _bytes.getUint8(i + 1),
    ];
    var start = 0;
    var length = 1;
    for (var i = 0; i < 8; i++) {
      var end = i;
      while (end < 8 && groups[end] == 0) {
        end++;
      }
      if (end - i > length) (start, length) = (i, end - i);
      if (end > i) i = end;
    }
    if (start == 0 && length == 5 && groups[5] == 0xffff) {
      return '::ffff:${_decimal(12)}';
    }
    String join(int from, int to) =>
        [for (var i = from; i < to; i++) groups[i].toRadixString(16)].join(':');
    return length == 1
        ? join(0, 8)
        : '${join(0, start)}::${join(start + length, 8)}';
  }

  @override
  String get host => _host ?? address;

  @override
  Uint8List get rawAddress => _listOf(_bytes, _bytes.length);

  @override
  bool get isLoopback => switch (_address.family) {
    .ipv4 => _bytes.getUint8(0) == 127,
    .ipv6 => _groups == '::1',
    .unix => false,
  };

  @override
  bool get isLinkLocal => switch (_address.family) {
    .ipv4 => _bytes.getUint8(0) == 169 && _bytes.getUint8(1) == 254,
    .ipv6 => _bytes.getUint8(0) == 0xfe && _bytes.getUint8(1) & 0xc0 == 0x80,
    .unix => false,
  };

  @override
  bool get isMulticast => switch (_address.family) {
    .ipv4 => _bytes.getUint8(0) & 0xf0 == 0xe0,
    .ipv6 => _bytes.getUint8(0) == 0xff,
    .unix => false,
  };

  /// The name of the records that lead from the address to its name.
  String get _reverseName {
    final digits = _address.family == .ipv4
        ? [for (var i = 0; i < 4; i++) '${_bytes.getUint8(i)}']
        : [
            for (var i = 0; i < 32; i++)
              (_bytes.getUint8(i >> 1) >> 4 * (1 - i % 2) & 15).toRadixString(
                16,
              ),
          ];
    final zone = _address.family == .ipv4 ? 'in-addr' : 'ip6';
    return '${digits.reversed.join('.')}.$zone.arpa.';
  }

  @override
  Future<InternetAddress> reverse() async {
    if (type == .unix) return this;
    for (final (address, names) in readHosts()) {
      if (_Address(address) == this && names.isNotEmpty) {
        return _Address(_address, names.first);
      }
    }
    final query = NameQuery(_reverseName, NameRecord.pointer);
    await _answerOf(query);
    if (query.name case final name?) return _Address(_address, name);
    throw SocketException(
      "Failed to look up the name of '$address'",
      osError: OSError(query.failure!),
      address: this,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! _Address || other.type != type) return false;
    final bytes = other._bytes;
    if (bytes.length != _bytes.length) return false;
    for (var i = 0; i < _bytes.length; i++) {
      if (bytes.getUint8(i) != _bytes.getUint8(i)) return false;
    }
    return _address.scope == other._address.scope;
  }

  @override
  int get hashCode => Object.hashAll([
    for (var i = 0; i < _bytes.length; i++) _bytes.getUint8(i),
  ]);

  @override
  String toString() => "InternetAddress('$address', ${type.name})";
}

/// Finds the addresses of a host: from its numbers, the files of the system, or
/// the answers to [queries].
final class _Lookup(final String _host, final InternetAddressType _type) {
  this {
    if (_host.isEmpty) return;
    if (parseAddress(_host) case final address?) {
      _known.add(address);
      return;
    }
    for (final (address, names) in readHosts()) {
      if (names.contains(_host)) _known.add(address);
    }
    if (_known.isNotEmpty) return;
    // Names of this system never reach a server.
    // https://www.rfc-editor.org/rfc/rfc6761#section-6.3
    if (_host == 'localhost' || _host.endsWith('.localhost')) {
      _known.addAll([parseAddress('127.0.0.1')!, parseAddress('::1')!]);
      return;
    }
    if (_endsInNumber(_host)) return;
    queries = [
      if (_type != .IPv6) NameQuery(_host, NameRecord.ipv4),
      if (_type != .IPv4) NameQuery(_host, NameRecord.ipv6),
    ];
  }

  /// Whether the last label of [host] is a number, which no name has. Others
  /// read such a text as an address, and a server may do so too.
  /// https://www.rfc-editor.org/rfc/rfc1123#section-2.1
  static bool _endsInNumber(String host) {
    final end = host.endsWith('.') ? host.length - 1 : host.length;
    if (end == 0) return false;
    var at = host.lastIndexOf('.', end - 1) + 1;
    final isHexadecimal =
        host.startsWith('0x', at) || host.startsWith('0X', at);
    if (isHexadecimal) at += 2;
    for (; at < end; at++) {
      final unit = host.codeUnitAt(at) | 0x20;
      final isDigit =
          unit >= 0x30 && unit <= 0x39 ||
          isHexadecimal && unit >= 0x61 && unit <= 0x66;
      if (!isDigit) return false;
    }
    return true;
  }

  final _known = <SocketAddress>[];
  List<NameQuery> queries = const [];

  List<InternetAddress> get result {
    final all = [..._known, for (final query in queries) ...query.addresses];
    final addresses = [
      for (final address in all)
        if (_type == .any || _type == ._of(address.family))
          _Address(address, _host),
    ];
    if (addresses.isNotEmpty) return addresses;
    final failure = queries.firstOrNull?.failure ?? 'No such name';
    throw SocketException(
      "Failed host lookup: '$_host'",
      osError: OSError(failure),
    );
  }
}

/// Completes once [query] is over.
Future<void> _answerOf(NameQuery query) {
  if (query.isOver) return Future.value();
  final done = Completer<void>();
  _NameWatcher(query, query.file, done)._start();
  return done.future;
}

/// Waits for the current descriptor of a query.
final class _NameWatcher(
  final NameQuery _query,
  super.file,
  final Completer<void> _done,
) extends Watcher {
  Timer? _timer;

  void _start() {
    final writes = _query.awaitsWriting;
    watch(forReading: !writes, forWriting: writes);
    final left = _query.nanosecondsLeft;
    if (left >= 0) {
      _timer = Timer(Duration(microseconds: left ~/ 1000 + 1), _proceed);
    }
  }

  void _proceed() {
    // The query may close its descriptor and open another.
    unwatch();
    _timer?.cancel();
    _query.proceed();
    if (_query.isOver) return _done.complete();
    _NameWatcher(_query, _query.file, _done)._start();
  }

  @override
  void onReadable() => _proceed();

  @override
  void onWritable() => _proceed();
}

/// An address of a [NetworkInterface].
abstract interface class InterfaceAddress() implements InternetAddress {
  /// The number of bits that the addresses of the network have in common.
  int get prefixLength;

  /// The address for all of the network, which only IPv4 has.
  InternetAddress? get broadcast;
}

final class _InterfaceAddress(final InterfaceEntry _entry)
    extends _Address
    implements InterfaceAddress {
  this : super(_entry.address);

  @override
  int get prefixLength => _entry.prefixLength;

  @override
  InternetAddress? get broadcast {
    if (type != .IPv4) return null;
    // All bits after the network, by RFC 922.
    final host = 0xffffffff >> prefixLength;
    final bytes = Bytes(4);
    for (var i = 0; i < 4; i++) {
      bytes.set8(i, _entry.address.address.getUint8(i) | host >> 24 - 8 * i);
    }
    return _Address(SocketAddress(.ipv4, bytes, 0));
  }
}

/// A network card, or what looks like one.
abstract interface class NetworkInterface() {
  String get name;
  int get index;
  List<InterfaceAddress> get addresses;

  @Deprecated('listSupported is always true.')
  static bool get listSupported => true;

  /// The interfaces in use that have an address of the [type].
  static Future<List<NetworkInterface>> list({
    bool includeLoopback = false,
    bool includeLinkLocal = false,
    InternetAddressType type = .any,
  }) => _later(() {
    final interfaces = <String, _NetworkInterface>{};
    for (final entry in listInterfaces()) {
      final address = _InterfaceAddress(entry);
      if (entry.isLoopback && !includeLoopback ||
          address.isLinkLocal && !includeLinkLocal ||
          type != .any && address.type != type) {
        continue;
      }
      interfaces
          .putIfAbsent(
            entry.name,
            () => _NetworkInterface(entry.name, entry.index),
          )
          .addresses
          .add(address);
    }
    return interfaces.values.toList();
  });
}

final class _NetworkInterface(
  @override final String name,
  @override final int index,
) implements NetworkInterface {
  @override
  final addresses = <InterfaceAddress>[];

  @override
  String toString() =>
      "NetworkInterface(name: '$name', index: $index, addresses: $addresses)";
}

/// The port, if it is one.
int _checkPort(int port) =>
    RangeError.checkValueInInterval(port, 0, 0xffff, 'port');

/// The addresses that [host], a name or an [InternetAddress], stands for.
FutureOr<List<InternetAddress>> _addressesOf(Object? host) => switch (host) {
  final InternetAddress address => [address],
  final String name => InternetAddress.lookup(name),
  _ => throw ArgumentError.value(host, 'host', 'Neither a name nor an address'),
};

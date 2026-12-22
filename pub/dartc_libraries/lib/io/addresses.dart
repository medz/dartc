part of 'io.dart';

final class const InternetAddressType._(this._value) {
  static const InternetAddressType IPv4 = InternetAddressType._(0);
  static const InternetAddressType IPv6 = InternetAddressType._(1);
  static const InternetAddressType unix = InternetAddressType._(2);
  static const InternetAddressType any = InternetAddressType._(-1);

  final int _value;
  String get name =>
      const ['IPv4', 'IPv6', 'Unix'].elementAtOrNull(_value) ?? 'ANY';
  @override
  String toString() => 'InternetAddressType: $name';
}

abstract interface class InternetAddress {
  external static InternetAddress get loopbackIPv4;
  external static InternetAddress get loopbackIPv6;
  external static InternetAddress get anyIPv4;
  external static InternetAddress get anyIPv6;
  InternetAddressType get type;
  String get address;
  String get host;
  Uint8List get rawAddress;
  bool get isLoopback;
  bool get isLinkLocal;
  bool get isMulticast;
  external factory(String address, {InternetAddressType? type});
  external factory fromRawAddress(
    Uint8List rawAddress, {
    InternetAddressType? type,
  });
  Future<InternetAddress> reverse();
  external static Future<List<InternetAddress>> lookup(
    String host, {
    InternetAddressType type = InternetAddressType.any,
  });
  external static InternetAddress? tryParse(String address);
}

abstract interface class InterfaceAddress() implements InternetAddress {
  int get prefixLength;
  InternetAddress? get broadcast;
}

abstract interface class NetworkInterface() {
  String get name;
  int get index;
  List<InterfaceAddress> get addresses;
  @Deprecated('listSupported is always true.')
  external static bool get listSupported;
  external static Future<List<NetworkInterface>> list({
    bool includeLoopback = false,
    bool includeLinkLocal = false,
    InternetAddressType type = InternetAddressType.any,
  });
}

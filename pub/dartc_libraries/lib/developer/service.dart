part of 'developer.dart';

/// The version and address of the service protocol, which a compiled program
/// does not support.
final class ServiceProtocolInfo(final Uri? serverUri) {
  final int majorVersion = 0;
  final int minorVersion = 0;

  Uri? get serverWebSocketUri => switch (serverUri) {
    null => null,
    final uri => uri.replace(
      scheme: uri.isScheme('https') ? 'wss' : 'ws',
      pathSegments: [
        ...uri.pathSegments.where((segment) => segment.isNotEmpty),
        'ws',
      ],
    ),
  };

  @override
  String toString() =>
      'Service protocol $majorVersion.$minorVersion at $serverUri';
}

final class Service() {
  static Future<ServiceProtocolInfo> getInfo() async =>
      ServiceProtocolInfo(null);

  static Future<ServiceProtocolInfo> controlWebServer({
    bool enable = false,
    bool? silenceOutput,
  }) => getInfo();

  static String? getIsolateId(Isolate isolate) => null;

  @Deprecated('Use getIsolateId instead')
  static String? getIsolateID(Isolate isolate) => null;

  static String? getObjectId(Object object) => null;
}

part of 'io.dart';

abstract class WebSocketStatus() {
  static const int normalClosure = 1000;
  static const int goingAway = 1001;
  static const int protocolError = 1002;
  static const int unsupportedData = 1003;
  static const int reserved1004 = 1004;
  static const int noStatusReceived = 1005;
  static const int abnormalClosure = 1006;
  static const int invalidFramePayloadData = 1007;
  static const int policyViolation = 1008;
  static const int messageTooBig = 1009;
  static const int missingMandatoryExtension = 1010;
  static const int internalServerError = 1011;
  static const int reserved1015 = 1015;
}

class const CompressionOptions({
  this.clientNoContextTakeover = false,
  this.serverNoContextTakeover = false,
  this.clientMaxWindowBits,
  this.serverMaxWindowBits,
  this.enabled = true,
}) {
  static const CompressionOptions compressionDefault = CompressionOptions();
  static const CompressionOptions compressionOff = CompressionOptions(
    enabled: false,
  );
  final bool clientNoContextTakeover;
  final bool serverNoContextTakeover;
  final int? clientMaxWindowBits;
  final int? serverMaxWindowBits;
  final bool enabled;
}

abstract class WebSocketTransformer
    implements StreamTransformer<HttpRequest, WebSocket> {
  external factory({
    Function(List<String> protocols)? protocolSelector,
    CompressionOptions compression = CompressionOptions.compressionDefault,
    int maxPayloadLength = _mostPayload,
  });
  external static Future<WebSocket> upgrade(
    HttpRequest request, {
    Function(List<String> protocols)? protocolSelector,
    CompressionOptions compression = CompressionOptions.compressionDefault,
    int maxPayloadLength = _mostPayload,
  });
  external static bool isUpgradeRequest(HttpRequest request);
}

abstract class WebSocket implements Stream<dynamic>, StreamSink<dynamic> {
  static const int connecting = 0;
  static const int open = 1;
  static const int closing = 2;
  static const int closed = 3;
  abstract Duration? pingInterval;
  external static Future<WebSocket> connect(
    String url, {
    Iterable<String>? protocols,
    Map<String, dynamic>? headers,
    CompressionOptions compression = CompressionOptions.compressionDefault,
    HttpClient? customClient,
    int maxPayloadLength = _mostPayload,
  });
  @Deprecated(
    'This constructor will be removed in Dart 2.0. Use `implements`'
    ' instead of `extends` if implementing this abstract class.',
  )
  new();
  external factory fromUpgradedSocket(
    Socket socket, {
    String? protocol,
    bool? serverSide,
    CompressionOptions compression = CompressionOptions.compressionDefault,
    int maxPayloadLength = _mostPayload,
  });
  int get readyState;
  String get extensions;
  String? get protocol;
  int? get closeCode;
  String? get closeReason;
  Future close([int? code, String? reason]);
  void add(data);
  void addError(Object error, [StackTrace? stackTrace]);
  Future addStream(Stream stream);
  void addUtf8Text(List<int> bytes);
  external static String? get userAgent;
  external static set userAgent(String? userAgent);
}

/// A web socket failed.
class const WebSocketException([
  final String message = '',

  /// The status with which a server refused the connection.
  final int? httpStatusCode,
]) implements IOException {
  @override
  String toString() => _describe('WebSocketException', message, null);
}

/// The most bytes in a message, unless a program asks for another number.
const _mostPayload = 0x7ffffffffffffc17;

part of 'io.dart';

abstract class HttpServer implements Stream<HttpRequest> {
  abstract String? serverHeader;
  HttpHeaders get defaultResponseHeaders;
  abstract bool autoCompress;
  abstract Duration? idleTimeout;
  static Future<HttpServer> bind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async {
    final sockets = await ServerSocket.bind(
      address,
      port,
      backlog: backlog,
      v6Only: v6Only,
      shared: shared,
    );
    return _HttpServer(sockets, isOwner: true);
  }

  static Future<HttpServer> bindSecure(
    dynamic address,
    int port,
    SecurityContext context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool shared = false,
  }) async {
    final sockets = await SecureServerSocket.bind(
      address,
      port,
      context,
      backlog: backlog,
      v6Only: v6Only,
      requestClientCertificate: requestClientCertificate,
      shared: shared,
    );
    return _HttpServer(sockets, isOwner: true);
  }

  factory listenOn(ServerSocket serverSocket) =>
      _HttpServer(serverSocket, isOwner: false);
  Future close({bool force = false});
  int get port;
  InternetAddress get address;
  set sessionTimeout(int timeout);
  HttpConnectionsInfo connectionsInfo();
}

class HttpConnectionsInfo() {
  int total = 0;
  int active = 0;
  int idle = 0;
  int closing = 0;
}

abstract interface class HttpSession() implements Map {
  String get id;
  void destroy();
  set onTimeout(void Function() callback);
  bool get isNew;
}

abstract interface class HttpRequest() implements Stream<Uint8List> {
  int get contentLength;
  String get method;
  Uri get uri;
  Uri get requestedUri;
  HttpHeaders get headers;
  List<Cookie> get cookies;
  bool get persistentConnection;
  X509Certificate? get certificate;
  HttpSession get session;
  String get protocolVersion;
  HttpConnectionInfo? get connectionInfo;
  HttpResponse get response;
}

abstract interface class HttpResponse() implements IOSink {
  abstract int contentLength;
  abstract int statusCode;
  abstract String reasonPhrase;
  abstract bool persistentConnection;
  abstract Duration? deadline;
  abstract bool bufferOutput;
  HttpHeaders get headers;
  List<Cookie> get cookies;
  Future redirect(Uri location, {int status = HttpStatus.movedTemporarily});
  Future<Socket> detachSocket({bool writeHeaders = true});
  HttpConnectionInfo? get connectionInfo;
}

abstract interface class HttpConnectionInfo() {
  InternetAddress get remoteAddress;
  int get remotePort;
  int get localPort;
}

/// HTTP was not followed.
class const HttpException(final String message, {final Uri? uri})
    implements IOException {
  @override
  String toString() =>
      'HttpException: $message${uri == null ? '' : ', uri = $uri'}';
}

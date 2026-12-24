part of 'io.dart';

abstract interface class HttpClient {
  static const int defaultHttpPort = 80;
  static const int defaultHttpsPort = 443;

  /// Whether requests tell the timeline of `dart:developer` about themselves,
  /// which nobody listens to in a compiled program.
  static bool enableTimelineLogging = false;
  abstract Duration idleTimeout;
  abstract Duration? connectionTimeout;
  abstract int? maxConnectionsPerHost;
  abstract bool autoUncompress;
  abstract String? userAgent;
  factory({SecurityContext? context}) => switch (HttpOverrides.current) {
    null => _HttpClient(context),
    final overrides => overrides.createHttpClient(context),
  };
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  );
  Future<HttpClientRequest> openUrl(String method, Uri url);
  Future<HttpClientRequest> get(String host, int port, String path);
  Future<HttpClientRequest> getUrl(Uri url);
  Future<HttpClientRequest> post(String host, int port, String path);
  Future<HttpClientRequest> postUrl(Uri url);
  Future<HttpClientRequest> put(String host, int port, String path);
  Future<HttpClientRequest> putUrl(Uri url);
  Future<HttpClientRequest> delete(String host, int port, String path);
  Future<HttpClientRequest> deleteUrl(Uri url);
  Future<HttpClientRequest> patch(String host, int port, String path);
  Future<HttpClientRequest> patchUrl(Uri url);
  Future<HttpClientRequest> head(String host, int port, String path);
  Future<HttpClientRequest> headUrl(Uri url);
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  );
  void addCredentials(Uri url, String realm, HttpClientCredentials credentials);
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  );
  set findProxy(String Function(Uri url)? f);
  static String findProxyFromEnvironment(
    Uri url, {
    Map<String, String>? environment,
  }) => switch (HttpOverrides.current) {
    null => _findProxy(url, environment),
    final overrides => overrides.findProxyFromEnvironment(url, environment),
  };
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  );
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  );
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  );
  set keyLog(dynamic Function(String line)? callback);
  void close({bool force = false});
}

abstract interface class HttpClientRequest() implements IOSink {
  abstract bool persistentConnection;
  abstract bool followRedirects;
  abstract int maxRedirects;
  String get method;
  Uri get uri;
  abstract int contentLength;
  abstract bool bufferOutput;
  HttpHeaders get headers;
  List<Cookie> get cookies;
  @override
  Future<HttpClientResponse> get done;
  @override
  Future<HttpClientResponse> close();
  HttpConnectionInfo? get connectionInfo;
  void abort([Object? exception, StackTrace? stackTrace]);
}

abstract interface class HttpClientResponse() implements Stream<List<int>> {
  int get statusCode;
  String get reasonPhrase;
  int get contentLength;
  HttpClientResponseCompressionState get compressionState;
  bool get persistentConnection;
  bool get isRedirect;
  List<RedirectInfo> get redirects;
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]);
  HttpHeaders get headers;
  Future<Socket> detachSocket();
  List<Cookie> get cookies;
  X509Certificate? get certificate;
  HttpConnectionInfo? get connectionInfo;
}

enum HttpClientResponseCompressionState() {
  notCompressed,
  decompressed,
  compressed,
}

abstract interface class HttpClientCredentials() {}

abstract final class HttpClientBasicCredentials
    implements HttpClientCredentials {
  factory(String username, String password) = _BasicCredentials;
}

abstract final class HttpClientBearerCredentials
    implements HttpClientCredentials {
  factory(String token) = _BearerCredentials;
}

abstract final class HttpClientDigestCredentials
    implements HttpClientCredentials {
  factory(String username, String password) = _DigestCredentials;
}

abstract interface class RedirectInfo() {
  int get statusCode;
  String get method;
  Uri get location;
}

/// A client was redirected too often or in a circle.
class const RedirectException(
  @override final String message,
  final List<RedirectInfo> redirects,
) implements HttpException {
  @override
  String toString() => 'RedirectException: $message';

  @override
  Uri? get uri => redirects.isEmpty ? null : redirects.last.location;
}

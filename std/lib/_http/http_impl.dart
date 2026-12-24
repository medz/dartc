// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of "dart:_http";

abstract final class HttpProfiler {


  external static _HttpProfileData? startRequest(
    String method,
    Uri uri, {
    _HttpProfileData? parentRequest,
  }) ;






  external static _HttpProfileData? getHttpProfileRequest(String id) ;

  external static void clear() ;

  /// Returns a list of Maps, where each map conforms to the @HttpProfileRequest
  /// type defined in the dart:io service extension spec.
  external static List<Map<String, dynamic>> serializeHttpProfileRequests(
    int? updatedSince,
  ) ;







}

class _HttpProfileEvent {
  _HttpProfileEvent(this.name, this.arguments);
  final int timestamp ;
  final String name;
  final Map? arguments;

  external Map<String, dynamic> toJson() ;






}

class _HttpProfileData {
  _HttpProfileData(String method, this.uri, TimelineTask? parent)

 ;












  /// Adds an HTTP request event to the timeline and the list of events.
  external void requestEvent(String name, {Map? arguments}) ;





  external void proxyEvent(_Proxy proxy) ;












  external void appendRequestData(Uint8List data) ;




  external Map formatHeaders(HttpHeaders headers) ;







  external Map? formatConnectionInfo(HttpConnectionInfo? connectionInfo) ;








  external void finishRequest({required HttpClientRequest request}) ;




















  /// Marks the response as "started."
  external void startResponse({required HttpClientResponse response}) ;



































  external void finishRequestWithError(String error) ;







  /// Marks the response as "finished."
  external void finishResponse() ;










  /// Marks the response as "finished" with an error.
  external void finishResponseWithError(String error) ;










  external void appendResponseData(Uint8List data) ;




  external Map<String, dynamic> toJson({required bool ref}) ;

































  static final String isolateId ;

  bool requestInProgress ;

  /// Whether the response-processing has started, and has not yet finished.
  ///
  /// This field has three meaningful states:
  /// * `null`: processing the response has not started.
  /// * `true`: processing the response has started.
  /// * `false`: processing the response has finished.
  bool? responseInProgress;

  late final String id;
  final String method;
  final Uri uri;

  late final int requestStartTimestamp;
  late final int requestEndTimestamp;
  Map<String, dynamic>? requestDetails;
  Map<String, dynamic>? proxyDetails;
  final requestBody = <int>[];
  String? requestError;
  final requestEvents = <_HttpProfileEvent>[];

  late final int responseStartTimestamp;
  late final int responseEndTimestamp;
  Map<String, dynamic>? responseDetails;
  final responseBody = <int>[];
  String? responseError;

  external int get lastUpdateTime ;




}



// TODO(ajohnsen): Use other way of getting a unique id.
mixin _ServiceObject {





}

class _CopyingBytesBuilder implements BytesBuilder {
  // Start with 1024 bytes.








  _CopyingBytesBuilder([int initialCapacity = 0])


;

  external void add(List<int> bytes) ;

















  external void addByte(int byte) ;
























  external Uint8List takeBytes() ;






  external Uint8List toBytes() ;






  external int get length ;

  external bool get isEmpty ;

  external bool get isNotEmpty ;

  external void clear() ;














}



typedef _BytesConsumer = void Function(List<int> bytes);

class _HttpIncoming extends Stream<Uint8List> {
  final int _transferLength;

  final Stream<Uint8List> _stream;

  bool fullBodyRead ;

  // Common properties.
  final _HttpHeaders headers;
  bool upgraded ;

  // ClientResponse properties.
  int? statusCode;
  String? reasonPhrase;

  // Request properties.
  String? method;
  Uri? uri;

  bool hasSubscriber ;

  // The transfer length if the length of the message body as it
  // appears in the message (RFC 2616 section 4.4). This can be -1 if
  // the length of the massage body is not known due to transfer
  // codings.
  external int get transferLength ;

  _HttpIncoming(this.headers, this._transferLength, this._stream);

  external StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;













  // Is completed once all data have been received.
  external Future<bool> get dataDone ;

  external void close(bool closing) ;




}

abstract class _HttpInboundMessageListInt extends Stream<List<int>> {
  final _HttpIncoming _incoming;


  _HttpInboundMessageListInt(this._incoming);

  external List<Cookie> get cookies ;

  external _HttpHeaders get headers ;
  external String get protocolVersion ;
  external int get contentLength ;
  external bool get persistentConnection ;
}

abstract class _HttpInboundMessage extends Stream<Uint8List> {
  final _HttpIncoming _incoming;


  _HttpInboundMessage(this._incoming);

  external List<Cookie> get cookies ;

  external _HttpHeaders get headers ;
  external String get protocolVersion ;
  external int get contentLength ;
  external bool get persistentConnection ;
}

class _HttpRequest extends _HttpInboundMessage implements HttpRequest {
  final HttpResponse response;

  final _HttpServer _httpServer;

  final _HttpConnection _httpConnection;





  _HttpRequest(
    this.response,
    _HttpIncoming _incoming,
    this._httpServer,
    this._httpConnection,
  )  ;






















  external StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;








  external Uri get uri ;

  external Uri get requestedUri ;



































  external String get method ;

  external HttpSession get session ;








  external HttpConnectionInfo? get connectionInfo ;

  external X509Certificate? get certificate ;




}

class _HttpClientResponse extends _HttpInboundMessageListInt
    implements HttpClientResponse {
  external List<RedirectInfo> get redirects ;

  // The HttpClient this response belongs to.
  final _HttpClient _httpClient;

  // The HttpClientRequest of this response.
  final _HttpClientRequest _httpRequest;

  // The compression state of this response.
  final HttpClientResponseCompressionState compressionState;

  final _HttpProfileData? _profileData;

  _HttpClientResponse(
    _HttpIncoming _incoming,
    this._httpRequest,
    this._httpClient,
    this._profileData,
  )
 ;

















  external int get statusCode ;
  external String get reasonPhrase ;

  external X509Certificate? get certificate ;





  external List<Cookie> get cookies ;













  external bool get isRedirect ;












  external Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) ;





































  external StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;








































  external Future<Socket> detachSocket() ;





  external HttpConnectionInfo? get connectionInfo ;



































































































































































}

class _ToUint8List extends Converter<List<int>, Uint8List> {
  const _ToUint8List();

  external Uint8List convert(List<int> input) ;

  external Sink<List<int>> startChunkedConversion(Sink<Uint8List> sink) ;


}

class _Uint8ListConversionSink implements Sink<List<int>> {
  const _Uint8ListConversionSink(this._target);

  final Sink<Uint8List> _target;

  external void add(List<int> data) ;



  external void close() ;


}

class _StreamSinkImpl<T> implements StreamSink<T> {
  final StreamConsumer<T> _target;







  _StreamSinkImpl(this._target);

  external void add(T data) ;






  external void addError(Object error, [StackTrace? stackTrace]) ;






  external Future addStream(Stream<T> stream) ;



















  external Future flush() ;















  external Future close() ;



















  external Future get done ;






















































}

class _IOSinkImpl extends _StreamSinkImpl<List<int>> implements IOSink {
  Encoding _encoding;


  final _HttpProfileData? _profileData;
  _IOSinkImpl(
    StreamConsumer<List<int>> target,
    this._encoding,
    this._profileData,
  ) ;

  external Encoding get encoding ;

  external void set encoding(Encoding value) ;
















  external void write(Object? obj) ;





  external void writeAll(Iterable objects, [String separator = ""]) ;















  external void writeln([Object? object = ""]) ;



  external void writeCharCode(int charCode) ;


}

abstract class _HttpOutboundMessage<T> extends _IOSinkImpl {
  // Used to mark when the body should be written. This is used for HEAD
  // requests and in error handling.







  final _HttpHeaders headers;

  _HttpOutboundMessage(
    Uri uri,
    String protocolVersion,
    _HttpOutgoing outgoing,
    _HttpProfileData? profileData, {
    _HttpHeaders? initialHeaders,
  })








 ;




  external int get contentLength ;
  external void set contentLength(int contentLength) ;



  external bool get persistentConnection ;
  external void set persistentConnection(bool p) ;



  external bool get bufferOutput ;
  external void set bufferOutput(bool bufferOutput) ;




  external Encoding get encoding ;













  external void add(List<int> data) ;





  external Future addStream(Stream<List<int>> s) ;











  external void write(Object? obj) ;










}

class _HttpResponse extends _HttpOutboundMessage<HttpResponse>
    implements HttpResponse {







  _HttpResponse(
    Uri uri,
    String protocolVersion,
    _HttpOutgoing outgoing,
    HttpHeaders defaultHeaders,
    String? serverHeader,
  )





 ;







  external List<Cookie> get cookies ;

  external int get statusCode ;
  external void set statusCode(int statusCode) ;




  external String get reasonPhrase ;
  external void set reasonPhrase(String reasonPhrase) ;




  external Future redirect(Uri location, {int status = HttpStatus.movedTemporarily}) ;






  external Future<Socket> detachSocket({bool writeHeaders = true}) ;






















  external HttpConnectionInfo? get connectionInfo ;

  external Duration? get deadline ;

  external void set deadline(Duration? d) ;



























































































































































}

class _HttpClientRequest extends _HttpOutboundMessage<HttpClientResponse>
    implements HttpClientRequest {
  final String method;
  final Uri uri;
  final List<Cookie> cookies ;

  // The HttpClient this request belongs to.
  final _HttpClient _httpClient;
  final _HttpClientConnection _httpClientConnection;






  final _Proxy _proxy;



  // TODO(ajohnsen): Get default value from client?








  _HttpClientRequest(
    _HttpOutgoing outgoing,
    this.uri,
    this.method,
    this._proxy,
    this._httpClient,
    this._httpClientConnection,
    _HttpProfileData? _profileData,
  )  ;























  external Future<HttpClientResponse> get done ;




  external Future<HttpClientResponse> close() ;







  external int get maxRedirects ;
  external void set maxRedirects(int maxRedirects) ;




  external bool get followRedirects ;
  external void set followRedirects(bool followRedirects) ;




  external HttpConnectionInfo? get connectionInfo ;

























































  // Generate the request URI based on the method and proxy.





























  external void add(List<int> data) ;




  external void write(Object? obj) ;




















































  external void abort([Object? exception, StackTrace? stackTrace]) ;







}

// Used by _HttpOutgoing as a target of a chunked converter for gzip
// compression.
class _HttpGZipSink extends ByteConversionSink {
  final _BytesConsumer _consume;
  _HttpGZipSink(this._consume);

  external void add(List<int> chunk) ;



  external void addSlice(List<int> chunk, int start, int end, bool isLast) ;









  external void close() ;
}

// The _HttpOutgoing handles all of the following:
//  - Buffering
//  - GZip compression
//  - Content-Length validation.
//  - Errors.
//
// Most notable is the GZip compression, that uses a double-buffering system,
// one before gzip (_gzipBuffer) and one after (_buffer).
class _HttpOutgoing implements StreamConsumer<List<int>> {



















  final Socket socket;

  bool ignoreBody ;
  bool headersWritten ;






  bool chunked ;


  int? contentLength;




  // _gzipAdd is set iff the sink is being added to. It's used to specify where
  // gzipped data should be taken (sometimes a controller, sometimes a socket).






  _HttpOutboundMessage? outbound;

  _HttpOutgoing(this.socket);

  // Returns either a future or 'null', if it was able to write headers
  // immediately.
  external Future<void>? writeHeaders({
    bool drainRequest = true,
    bool setOutgoing = true,
  }) ;















































  external Future addStream(Stream<List<int>> stream) ;























































































  external Future close() ;
































































































  external Future<Socket> get done ;

  external void setHeader(List<int> data, int length) ;





  external void set gzip(bool value) ;






















































































































}

class _HttpClientConnection {
  final String key;
  final Socket _socket;
  final bool _proxyTunnel;
  final SecurityContext? _context;


  final _HttpClient _httpClient;


  bool closed ;





  _HttpClientConnection(
    this.key,
    this._socket,
    this._httpClient, [
    this._proxyTunnel = false,
    this._context,
  ])  ;



























































































  external _HttpClientRequest send(
    Uri uri,
    int port,
    String method,
    _Proxy proxy,
    _HttpProfileData? profileData,
  ) ;



























































































































































  external Future<Socket> detachSocket() ;





  external void destroy() ;





  external void destroyFromExternal() ;













  external void closeFromExternal() ;







  external Future<_HttpClientConnection> createProxyTunnel(
    String host,
    int port,
    _Proxy proxy,
    bool Function(X509Certificate certificate) callback,
    _HttpProfileData? profileData,
  ) ;






























































  external HttpConnectionInfo? get connectionInfo ;

  external static makeKey(bool isSecure, String host, int port) ;



  external void stopTimer() ;




  external void startTimer() ;






}

class _ConnectionInfo {
  final _HttpClientConnection connection;
  final _Proxy proxy;

  _ConnectionInfo(this.connection, this.proxy);
}

class _ConnectionTarget {
  // Unique key for this connection target.
  final String key;
  final String host;
  final int port;
  final bool isSecure;
  final SecurityContext? context;
  final Future<ConnectionTask<Socket>> Function(Uri, String?, int?)?
  connectionFactory;






  _ConnectionTarget(
    this.key,
    this.host,
    this.port,
    this.isSecure,
    this.context,
    this.connectionFactory,
  );

  external bool get isEmpty ;

  external bool get hasIdle ;

  external bool get hasActive ;

  external _HttpClientConnection takeIdle() ;














  external void addNewActive(_HttpClientConnection connection) ;



  external void returnConnection(_HttpClientConnection connection) ;







  external void connectionClosed(_HttpClientConnection connection) ;






  external void close(bool force) ;






















  external Future<_ConnectionInfo> connect(
    Uri uri,
    String uriHost,
    int uriPort,
    _Proxy proxy,
    _HttpClient client,
    _HttpProfileData? profileData,
  ) ;

















































































































}

typedef BadCertificateCallback = bool Function(
  X509Certificate cr,
  String host,
  int port,
);

class _HttpClient implements HttpClient {






  final SecurityContext? _context;










  external Duration get idleTimeout ;

  Duration? connectionTimeout;

  int? maxConnectionsPerHost;

  bool autoUncompress ;

  String? userAgent ;

  _HttpClient(this._context);

  external void set idleTimeout(Duration timeout) ;










  external set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) ;



  external void set keyLog(Function(String line)? callback) ;



  external Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) ;




























  external Future<HttpClientRequest> openUrl(String method, Uri url) ;


  external Future<HttpClientRequest> get(String host, int port, String path) ;


  external Future<HttpClientRequest> getUrl(Uri url) ;

  external Future<HttpClientRequest> post(String host, int port, String path) ;


  external Future<HttpClientRequest> postUrl(Uri url) ;

  external Future<HttpClientRequest> put(String host, int port, String path) ;


  external Future<HttpClientRequest> putUrl(Uri url) ;

  external Future<HttpClientRequest> delete(String host, int port, String path) ;


  external Future<HttpClientRequest> deleteUrl(Uri url) ;

  external Future<HttpClientRequest> head(String host, int port, String path) ;


  external Future<HttpClientRequest> headUrl(Uri url) ;

  external Future<HttpClientRequest> patch(String host, int port, String path) ;


  external Future<HttpClientRequest> patchUrl(Uri url) ;

  external void close({bool force = false}) ;









  external set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) ;



  external void addCredentials(Uri url, String realm, HttpClientCredentials cr) ;





  external set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) ;



  external void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials cr,
  ) ;





  external void set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) ;

  external set findProxy(String Function(Uri uri)? f) ;

























































































































  // Only visible for testing.
  external static bool shouldCopyHeaderOnRedirect(
    String headerKey, {
    required Uri originalUrl,
    required Uri redirectUrl,
  }) ;















































  // Return a live connection to the idle pool.





  // Remove a closed connection from the active set.












  // Remove a closed connection and not issue _closeConnections(). If the close
  // is signaled from user by calling close(), _closeConnections() was called
  // and prevent further calls.





































  // Get a new _HttpClientConnection, from the matching _ConnectionTarget.









































































































































}

final class _HttpConnection extends LinkedListEntry<_HttpConnection>
    with _ServiceObject {





  // Use HashMap, as we don't need to keep order.



  final Socket _socket;
  final _HttpServer _httpServer;






  _HttpConnection(this._socket, this._httpServer)
     ;

































































  external void markIdle() ;



  external bool get isMarkedIdle ;

  external void destroy() ;







  external Future<Socket> detachSocket() ;












  external HttpConnectionInfo? get connectionInfo ;




}

// Common interface of [ServerSocket] and [SecureServerSocket] used by
// [_HttpServer].
abstract interface class ServerSocketBase<T extends Socket>
    implements Stream<T> {
  int get port;
  InternetAddress get address;
  Future<void> close();
}

// HTTP server waiting for socket connections.
class _HttpServer extends Stream<HttpRequest>
    with _ServiceObject
    implements HttpServer {
  // Use default Map so we keep order.


  String? serverHeader;
  final HttpHeaders defaultResponseHeaders ;
  bool autoCompress ;




  external static Future<HttpServer> bind(
    address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  ) ;











  external static Future<HttpServer> bindSecure(
    address,
    int port,
    SecurityContext? context,
    int backlog,
    bool v6Only,
    bool requestClientCertificate,
    bool shared,
  ) ;













  _HttpServer._(this._serverSocket, this._closeServer)
     ;





  _HttpServer.listenOn(this._serverSocket)

 ;














  external Duration? get idleTimeout ;

  external void set idleTimeout(Duration? duration) ;



















  external StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;


























  external Future close({bool force = false}) ;

































  external int get port ;




  external InternetAddress get address ;




  external set sessionTimeout(int timeout) ;



























  // Lazy init.



  external HttpConnectionsInfo connectionsInfo() ;



















  // Indicated if the http server has been closed.
  bool closed ;

  final ServerSocketBase _serverSocket;
  final bool _closeServer;

  // Set of currently connected clients.





}

class _ProxyConfiguration {
  static const String PROXY_PREFIX = "PROXY ";
  static const String DIRECT_PREFIX = "DIRECT";

  _ProxyConfiguration(String configuration)  ;


















































  const _ProxyConfiguration.direct() : proxies = const [_Proxy.direct()];

  final List<_Proxy> proxies;
}

class _Proxy {
  final String? host;
  final int? port;
  final String? username;
  final String? password;
  final bool isDirect;

  const _Proxy(String this.host, int this.port, this.username, this.password)
    : isDirect = false;
  const _Proxy.direct()
    : host = null,
      port = null,
      username = null,
      password = null,
      isDirect = true;

  external bool get isAuthenticated ;
}

class _HttpConnectionInfo implements HttpConnectionInfo {
  InternetAddress remoteAddress;
  int remotePort;
  int localPort;

  _HttpConnectionInfo(this.remoteAddress, this.remotePort, this.localPort);

  external static _HttpConnectionInfo? create(Socket socket) ;









}

class _DetachedSocket extends Stream<Uint8List> implements Socket {
  final Stream<Uint8List> _incoming;
  final Socket _socket;

  _DetachedSocket(this._socket, this._incoming);

  external StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) ;








  external Encoding get encoding ;

  external void set encoding(Encoding value) ;



  external void write(Object? obj) ;



  external void writeln([Object? obj = ""]) ;



  external void writeCharCode(int charCode) ;



  external void writeAll(Iterable objects, [String separator = ""]) ;



  external void add(List<int> bytes) ;



  external void addError(Object error, [StackTrace? stackTrace]) ;


  external Future addStream(Stream<List<int>> stream) ;



  external void destroy() ;



  external Future flush() ;

  external Future close() ;

  external Future get done ;

  external int get port ;

  external InternetAddress get address ;

  external InternetAddress get remoteAddress ;

  external int get remotePort ;

  external bool setOption(SocketOption option, bool enabled) ;



  external Uint8List getRawOption(RawSocketOption option) ;



  external void setRawOption(RawSocketOption option) ;


}

enum _AuthenticationScheme {
  Unknown(),
  Basic(),
  Bearer(),
  Digest();

  factory _AuthenticationScheme.fromString(String scheme) ;







  external String toString() ;
}

abstract class _Credentials {
  final _HttpClientCredentials credentials;
  final String realm;
  bool used ;

  // Digest specific fields.
  late final String? ha1;
  String? nonce;
  String? algorithm;
  String? qop;
  int? nonceCount;

  _Credentials(this.credentials, this.realm) ;


















  external _AuthenticationScheme get scheme ;

  void authorize(HttpClientRequest request);
}

class _SiteCredentials extends _Credentials {
  Uri uri;

  _SiteCredentials(this.uri, realm, _HttpClientCredentials creds)
    ;

  external bool applies(Uri uri, _AuthenticationScheme? scheme) ;










  external void authorize(HttpClientRequest request) ;








}

class _ProxyCredentials extends _Credentials {
  String host;
  int port;

  _ProxyCredentials(this.host, this.port, realm, _HttpClientCredentials creds)
    ;

  external bool applies(_Proxy proxy, _AuthenticationScheme? scheme) ;




  external void authorize(HttpClientRequest request) ;







}

abstract class _HttpClientCredentials implements HttpClientCredentials {
  _AuthenticationScheme get scheme;
  void authorize(_Credentials credentials, _HttpClientRequest request);
  void authorizeProxy(_ProxyCredentials credentials, HttpClientRequest request);
}

final class _HttpClientBasicCredentials extends _HttpClientCredentials
    implements HttpClientBasicCredentials {
  String username;
  String password;

  _HttpClientBasicCredentials(this.username, this.password);

  external _AuthenticationScheme get scheme ;

  external String authorization() ;










  external void authorize(_Credentials _, HttpClientRequest request) ;



  external void authorizeProxy(_ProxyCredentials _, HttpClientRequest request) ;


}

final class _HttpClientBearerCredentials extends _HttpClientCredentials
    implements HttpClientBearerCredentials {
  String token;

  _HttpClientBearerCredentials(this.token) ;







  external _AuthenticationScheme get scheme ;

  external String authorization() ;



  external void authorize(_Credentials _, HttpClientRequest request) ;



  external void authorizeProxy(_ProxyCredentials _, HttpClientRequest request) ;


}

final class _HttpClientDigestCredentials extends _HttpClientCredentials
    implements HttpClientDigestCredentials {
  String username;
  String password;

  _HttpClientDigestCredentials(this.username, this.password);

  external _AuthenticationScheme get scheme ;

  external String authorization(_Credentials credentials, _HttpClientRequest request) ;






















































  external void authorize(_Credentials credentials, HttpClientRequest request) ;






  external void authorizeProxy(
    _ProxyCredentials credentials,
    HttpClientRequest request,
  ) ;





}

class _RedirectInfo implements RedirectInfo {
  final int statusCode;
  final String method;
  final Uri location;
  const _RedirectInfo(this.statusCode, this.method, this.location);
}









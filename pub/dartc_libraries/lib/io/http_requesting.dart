part of 'io.dart';

final class _HttpClient(final SecurityContext? _context) implements HttpClient {
  static final _defaultAgent =
      'Dart/${Platform.version.split('.').take(2).join('.')} (dart:io)';

  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;
  @override
  int? maxConnectionsPerHost;
  @override
  bool autoUncompress = true;
  @override
  String? userAgent = _defaultAgent;

  final _logins = <_Login>[];
  final _proxyLogins = <_Login>[];
  Future<bool> Function(Uri, String, String?)? _authenticate;
  Future<bool> Function(String, int, String, String?)? _authenticateProxy;
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? _factory;
  String Function(Uri)? _findProxyFor = HttpClient.findProxyFromEnvironment;
  bool Function(X509Certificate, String, int)? _acceptsBad;
  void Function(String)? _keyLog;

  // The connections, the ones without a request, and who waits for one.
  final _connections = <_Place, Set<_ClientConnection>>{};
  final _idle = <_Place, List<_ClientConnection>>{};
  final _waiting = <_Place, List<Completer<void>>>{};

  // How many connections are to come, and what can stop that.
  final _coming = <_Place, int>{};
  final _tasks = <ConnectionTask<Socket>>{};
  var _isClosed = false;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (_isClosed) throw StateError('The client is closed');
    if (!url.isScheme('http') && !url.isScheme('https')) {
      throw ArgumentError.value(url, 'url', 'Neither http nor https');
    }
    if (url.host.isEmpty) throw ArgumentError.value(url, 'url', 'Has no host');
    return _open(method, url.removeFragment());
  }

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) {
    final whole = path.split('#').first;
    final mark = whole.indexOf('?');
    return openUrl(
      method,
      Uri(
        scheme: 'http',
        host: host,
        port: port,
        path: mark < 0 ? whole : whole.substring(0, mark),
        query: mark < 0 ? null : whole.substring(mark + 1),
      ),
    );
  }

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  /// Opens a request, which can follow [previous].
  Future<_HttpClientRequest> _open(
    String method,
    Uri url, [
    _HttpClientRequest? previous,
  ]) async {
    final proxies = _proxiesOf(_findProxyFor?.call(url) ?? 'DIRECT');
    for (var i = 0; ; i++) {
      final proxy = proxies[i];
      final _ClientConnection connection;
      try {
        connection = await _connectionFor(url, proxy);
      } on Exception {
        if (i == proxies.length - 1) rethrow;
        continue;
      }
      return _request(connection, method.toUpperCase(), url, proxy, previous);
    }
  }

  _HttpClientRequest _request(
    _ClientConnection connection,
    String method,
    Uri url,
    _Proxy? proxy,
    _HttpClientRequest? previous, {
    bool isTunnel = false,
  }) {
    final request = _HttpClientRequest(
      this,
      connection,
      method,
      url,
      proxy,
      isTunnel: isTunnel,
    );
    if (previous != null) request._follow(previous);
    request._authorize();
    connection._begin(request);
    return request;
  }

  /// What the credentials of a proxy belong to, which is no address of HTTP.
  static Uri _placeOf(String host, int port) =>
      Uri(scheme: 'proxy', path: '$host:$port/');

  /// A connection that nobody uses.
  Future<_ClientConnection> _connectionFor(Uri url, _Proxy? proxy) async {
    final isSecure = url.isScheme('https');
    final _Place place = proxy == null || isSecure
        ? (isSecure: isSecure, host: url.host, port: url.port, proxy: proxy)
        : (isSecure: false, host: proxy.host, port: proxy.port, proxy: proxy);
    while (true) {
      if (_isClosed) throw StateError('The client is closed');
      if (_idle[place] case final idle? when idle.isNotEmpty) {
        return idle.removeLast();
      }
      final count = (_connections[place]?.length ?? 0) + (_coming[place] ?? 0);
      if (count < (maxConnectionsPerHost ?? 1 << 62)) break;
      final turn = Completer<void>();
      (_waiting[place] ??= []).add(turn);
      await turn.future;
    }
    _coming[place] = (_coming[place] ?? 0) + 1;
    try {
      final socket = await _dial(url, place);
      final connection = _ClientConnection(this, place, socket);
      (_connections[place] ??= {}).add(connection);
      return connection;
    } catch (_) {
      _wake(place);
      rethrow;
    } finally {
      final left = _coming[place]! - 1;
      left == 0 ? _coming.remove(place) : _coming[place] = left;
    }
  }

  void _wake(_Place place) {
    if (_waiting[place] case final waiting? when waiting.isNotEmpty) {
      waiting.removeAt(0).complete();
    }
  }

  /// Takes a connection whose request is over.
  void _release(_ClientConnection connection) {
    connection._rest();
    (_idle[connection._place] ??= []).add(connection);
    _wake(connection._place);
  }

  void _remove(_ClientConnection connection) {
    final place = connection._place;
    if (_connections[place] case final all?) {
      all.remove(connection);
      if (all.isEmpty) _connections.remove(place);
    }
    if (_idle[place] case final all?) {
      all.remove(connection);
      if (all.isEmpty) _idle.remove(place);
    }
    _wake(place);
  }

  /// Connects to [place] for [url].
  Future<Socket> _dial(Uri url, _Place place) async {
    final proxy = place.proxy;
    final host = proxy?.host ?? place.host;
    final port = proxy?.port ?? place.port;
    final isSecure = place.isSecure && proxy == null;
    final accepts = _acceptsBad;
    bool acceptsBad(X509Certificate certificate) =>
        accepts?.call(certificate, place.host, place.port) ?? false;

    final ConnectionTask<Socket> task;
    if (_factory case final factory?) {
      task = await factory(url, proxy?.host, proxy?.port);
    } else if (isSecure) {
      task = await SecureSocket.startConnect(
        host,
        port,
        context: _context,
        onBadCertificate: acceptsBad,
        keyLog: _keyLog,
      );
    } else {
      task = await Socket.startConnect(host, port);
    }
    final socket = await _finished(task, host, port);
    if (!place.isSecure || proxy == null) return socket;
    return SecureSocket.secure(
      await _tunnel(socket, url, place),
      host: place.host,
      context: _context,
      onBadCertificate: acceptsBad,
      keyLog: _keyLog,
    );
  }

  Future<Socket> _finished(
    ConnectionTask<Socket> task,
    String host,
    int port,
  ) async {
    _tasks.add(task);
    if (_isClosed) task.cancel();
    try {
      final limit = connectionTimeout;
      return await (limit == null
          ? task.socket
          : task.socket.timeout(
              limit,
              onTimeout: () {
                task.cancel();
                throw SocketException(
                  'No connection to $host:$port within $limit',
                );
              },
            ));
    } finally {
      _tasks.remove(task);
    }
  }

  /// Lets the proxy at the other end of [socket] pass all on to the server of
  /// [url].
  Future<Socket> _tunnel(Socket socket, Uri url, _Place place) async {
    final connection = _ClientConnection(this, place, socket);
    final response = await _request(
      connection,
      'CONNECT',
      url,
      place.proxy,
      null,
      isTunnel: true,
    ).close();
    final status = response.statusCode;
    if (status ~/ 100 == 2) {
      connection._forget();
      return socket;
    }
    connection._destroy();
    if (status == HttpStatus.proxyAuthenticationRequired &&
        await (response as _HttpClientResponse)._request._logIn(
          response,
          isProxy: true,
        )) {
      final proxy = place.proxy!;
      final task = await Socket.startConnect(proxy.host, proxy.port);
      return _tunnel(await _finished(task, proxy.host, proxy.port), url, place);
    }
    throw HttpException(
      'The proxy answered $status ${response.reasonPhrase}',
      uri: url,
    );
  }

  @override
  set authenticate(Future<bool> Function(Uri, String, String?)? f) =>
      _authenticate = f;
  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _Login(url, realm, credentials as _Credentials)._join(_logins);
  @override
  set authenticateProxy(
    Future<bool> Function(String, int, String, String?)? f,
  ) => _authenticateProxy = f;
  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _Login(
    _placeOf(host, port),
    realm,
    credentials as _Credentials,
  )._join(_proxyLogins);
  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? f,
  ) => _factory = f;
  @override
  set findProxy(String Function(Uri url)? f) => _findProxyFor = f;
  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _acceptsBad = callback;
  @override
  set keyLog(dynamic Function(String line)? callback) => _keyLog = callback;

  @override
  void close({bool force = false}) {
    _isClosed = true;
    final idle = _idle.values.expand((all) => all).toList();
    final all = _connections.values.expand((all) => all).toList();
    for (final connection in force ? all : idle) {
      connection._gone();
    }
    if (force) {
      for (final task in _tasks.toList()) {
        task.cancel();
      }
    }
    for (final place in _waiting.keys.toList()) {
      while (_waiting[place]!.isNotEmpty) {
        _wake(place);
      }
    }
  }
}

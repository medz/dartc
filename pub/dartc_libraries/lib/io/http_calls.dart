part of 'io.dart';

final class _HttpClientRequest(
  final _HttpClient _client,
  final _ClientConnection _connection,
  @override final String method,
  @override final Uri uri,
  final _Proxy? _proxy, {

  /// Whether it asks a proxy to pass everything on.
  final bool _isTunnel = false,
}) extends _OutgoingMessage implements HttpClientRequest {
  this
    : super(
        _Headers(
          1,
          uri.isScheme('https')
              ? HttpClient.defaultHttpsPort
              : HttpClient.defaultHttpPort,
        ),
        _MessageWriter(_connection._socket),
      ) {
    _response.future.ignore();
    _done.future.ignore();
    _fields._setAuthority(uri.host, uri.port);
    if (_isTunnel) return;
    _fields.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    if (_client.userAgent case final agent?) {
      _fields.set(HttpHeaders.userAgentHeader, agent);
    }
    if (_isBodiless) contentLength = 0;
  }

  /// Whether the method has no use for a body.
  bool get _isBodiless => method == 'GET' || method == 'HEAD';

  @override
  var followRedirects = true;
  @override
  var maxRedirects = 5;

  /// The requests that led to this one.
  List<_RedirectInfo> _redirects = const [];
  late Uri _first = uri;

  // The credentials that it has.
  _Login? _login, _proxyLogin;

  /// The nonces that those answered.
  String? _nonce, _proxyNonce;

  final _response = Completer<HttpClientResponse>();

  /// What the request asks for, in the words that the receiver needs.
  String get _address {
    if (_isTunnel) return '${_fields.host}:${uri.port}';
    final path = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    if (_proxy == null || uri.isScheme('https')) {
      return uri.path.isEmpty ? '/$path' : path;
    }
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return '${uri.scheme}://$host${uri.hasPort ? ':${uri.port}' : ''}$path';
  }

  /// Adds what is known to be asked for.
  void _authorize() {
    if (!_isTunnel) {
      if (uri.userInfo.isNotEmpty) {
        _fields.set(
          HttpHeaders.authorizationHeader,
          _BasicCredentials._of(Uri.decodeComponent(uri.userInfo)),
        );
      } else {
        _login = _use(
          _Login.among(_client._logins, uri),
          HttpHeaders.authorizationHeader,
        );
        _nonce = _login?._challenge?._nonce;
      }
    }
    final proxy = _proxy;
    if (proxy == null || uri.isScheme('https') && !_isTunnel) return;
    if (proxy.user case final user?) {
      _fields.set(
        HttpHeaders.proxyAuthorizationHeader,
        _BasicCredentials._of(user),
      );
    } else {
      _proxyLogin = _use(
        _Login.among(
          _client._proxyLogins,
          _HttpClient._placeOf(proxy.host, proxy.port),
        ),
        HttpHeaders.proxyAuthorizationHeader,
      );
      _proxyNonce = _proxyLogin?._challenge?._nonce;
    }
  }

  _Login? _use(_Login? login, String header) {
    final answer = login?._credentials._answer(
      login._realm,
      login._challenge,
      method,
      _address,
    );
    if (answer == null) return null;
    _fields.set(header, answer);
    return login;
  }

  static const _sensitive = {
    HttpHeaders.authorizationHeader,
    HttpHeaders.wwwAuthenticateHeader,
    HttpHeaders.proxyAuthorizationHeader,
    HttpHeaders.proxyAuthenticateHeader,
    HttpHeaders.cookieHeader,
  };

  /// Takes the settings and headers of [other], which this one follows. What
  /// tells about somebody only goes to the same domain.
  void _follow(_HttpClientRequest other) {
    followRedirects = other.followRedirects;
    maxRedirects = other.maxRedirects;
    bufferOutput = other.bufferOutput;
    _first = other._first;
    final isSame =
        uri.host == _first.host || uri.host.endsWith('.${_first.host}');
    _fields
      .._unfolded = other._fields._unfolded
      ..removeAll(HttpHeaders.acceptEncodingHeader)
      ..removeAll(HttpHeaders.userAgentHeader);
    other._fields._fields.forEach((key, field) {
      if (key == HttpHeaders.hostHeader ||
          key == HttpHeaders.contentLengthHeader ||
          key == HttpHeaders.transferEncodingHeader ||
          key == HttpHeaders.authorizationHeader && other._login != null ||
          key == HttpHeaders.proxyAuthorizationHeader ||
          !isSame && _sensitive.contains(key)) {
        return;
      }
      _fields._fields[key] = field;
    });
  }

  @override
  String get _startLine => '$method $_address HTTP/1.1';
  @override
  Encoding get _defaultEncoding => latin1;
  @override
  Encoding _unknownEncoding(String charset) =>
      throw UnsupportedError('Unknown character set $charset');

  @override
  _Framing _frame({required bool isEmpty}) {
    if (!_isToken(method)) throw HttpException('Invalid method "$method"');
    if (cookies.isNotEmpty) {
      _fields.add(
        HttpHeaders.cookieHeader,
        [for (final Cookie(:name, :value) in cookies) '$name=$value']
            .join('; '),
      );
    }
    if (_isTunnel) return .none;
    if (isEmpty && _isBodiless && contentLength <= 0) {
      _fields.removeAll(HttpHeaders.contentLengthHeader);
      return .none;
    }
    return _frameBody(isEmpty: isEmpty);
  }

  @override
  void _sent() => _connection._requestSent();

  @override
  void _failed(Object error, StackTrace trace) {
    if (!_done.isCompleted) _done.complete();
    if (!_response.isCompleted) _response.completeError(error, trace);
    _connection
      .._request = null
      .._destroy();
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    if (_response.isCompleted) return;
    _writer._end(
      exception ?? const HttpException('The request was aborted'),
      stackTrace ?? StackTrace.empty,
      isHidden: true,
    );
  }

  Future<void> _answered(_HttpClientResponse response) async {
    try {
      final last = await _resolve(response);
      if (!_response.isCompleted) _response.complete(last);
    } catch (error, trace) {
      if (!_response.isCompleted) _response.completeError(error, trace);
    }
  }

  /// The answer to give for [response], which can ask for another request.
  Future<HttpClientResponse> _resolve(_HttpClientResponse response) async {
    final status = response.statusCode;
    if (_isTunnel) return response;
    _login?._renew(_nonce, response.headers['authentication-info']);
    _proxyLogin?._renew(
      _proxyNonce,
      response.headers['proxy-authentication-info'],
    );
    if (status == HttpStatus.unauthorized && await _logIn(response) ||
        status == HttpStatus.proxyAuthenticationRequired &&
            await _logIn(response, isProxy: true)) {
      response._content._skip();
      final next = await _client._open(method, uri, this);
      next._redirects = _redirects;
      return next.close();
    }
    final isFollowed =
        followRedirects &&
        (_isBodiless || method == 'POST' && status == HttpStatus.seeOther) &&
        response.isRedirect &&
        response.headers[HttpHeaders.locationHeader] != null;
    if (!isFollowed) return response;
    response._content._skip();
    if (_redirects.length >= maxRedirects) {
      throw RedirectException('Redirected too often', response.redirects);
    }
    return response.redirect(method == 'POST' ? 'GET' : method);
  }

  /// Whether there are other credentials for [response] than those it had.
  Future<bool> _logIn(
    _HttpClientResponse response, {
    bool isProxy = false,
  }) async {
    final header = isProxy
        ? HttpHeaders.proxyAuthenticateHeader
        : HttpHeaders.wwwAuthenticateHeader;
    final challenge = _Challenge.among(response.headers[header] ?? const []);
    if (challenge == null || isProxy && _proxy == null) return false;
    final logins = isProxy ? _client._proxyLogins : _client._logins;
    final place = isProxy
        ? _HttpClient._placeOf(_proxy!.host, _proxy.port)
        : uri;
    final _Challenge(:scheme, :realm) = challenge;
    final known = _Login.among(logins, place, scheme: scheme, realm: realm);
    if (known != null &&
        (!identical(known, isProxy ? _proxyLogin : _login) ||
            challenge.isStale)) {
      known._take(challenge);
      return true;
    }
    final asked = isProxy
        ? _client._authenticateProxy?.call(
            _proxy!.host,
            _proxy.port,
            scheme,
            realm,
          )
        : _client._authenticate?.call(uri, scheme, realm);
    if (asked == null || !await asked) return false;
    // Whoever answers knows the credentials to use.
    _Login.among(logins, place, scheme: scheme)?._take(challenge);
    return true;
  }

  @override
  Future<HttpClientResponse> get done => _response.future;

  @override
  Future<HttpClientResponse> close() {
    super.close();
    return done;
  }

  @override
  HttpConnectionInfo? get connectionInfo => _connection._info;
}

final class const _RedirectInfo(
  @override final int statusCode,
  @override final String method,
  @override final Uri location,

  /// The location without a base.
  final Uri _address,
) implements RedirectInfo;

final class _HttpClientResponse(
  final _HttpClientRequest _request,
  @override final int statusCode,
  @override final String reasonPhrase,
  @override final _Headers headers,
  final _Body _content,
) extends Stream<List<int>> implements HttpClientResponse {
  /// Whether there is no body, not even an empty one that was compressed.
  final bool _isBodiless = _content._isOver;

  @override
  final HttpClientResponseCompressionState compressionState =
      headers[HttpHeaders.contentEncodingHeader]?.first.toLowerCase() != 'gzip'
      ? .notCompressed
      : _request._client.autoUncompress
      ? .decompressed
      : .compressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final bytes = _content._events.stream.cast<List<int>>();
    return (compressionState == .decompressed && !_isBodiless
            ? bytes.transform(gzip.decoder)
            : bytes)
        .listen(
          onData,
          onError: onError,
          onDone: onDone,
          cancelOnError: cancelOnError,
        );
  }

  @override
  int get contentLength => headers.contentLength;
  @override
  bool get persistentConnection => headers.persistentConnection;

  @override
  bool get isRedirect => switch (statusCode) {
    HttpStatus.movedPermanently ||
    HttpStatus.found ||
    HttpStatus.seeOther ||
    HttpStatus.temporaryRedirect ||
    HttpStatus.permanentRedirect => true,
    _ => false,
  };

  @override
  List<RedirectInfo> get redirects => _request._redirects;

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) async {
    final location =
        url ??
        switch (headers.value(HttpHeaders.locationHeader)) {
          final text? => Uri.parse(text),
          null => throw StateError('The response has no location'),
        };
    final target = _request.uri.resolveUri(location);
    final redirects = _request._redirects;
    if (followLoops != true &&
        redirects.any((redirect) => redirect._address == target)) {
      throw RedirectException('Redirected in a circle', redirects);
    }
    final used = method ?? _request.method;
    final next = await _request._client._open(used, target, _request);
    next._redirects = [
      ...redirects,
      _RedirectInfo(statusCode, used, location, target),
    ];
    return next.close();
  }

  @override
  Future<Socket> detachSocket() async {
    _request._connection._forget();
    return _request._connection._detach();
  }

  @override
  late final List<Cookie> cookies = [
    for (final text in headers[HttpHeaders.setCookieHeader] ?? const <String>[])
      Cookie.fromSetCookieValue(text),
  ];

  @override
  X509Certificate? get certificate => switch (_request._connection._socket) {
    final SecureSocket socket => socket.peerCertificate,
    _ => null,
  };
  @override
  HttpConnectionInfo? get connectionInfo => _request._connection._info;
}

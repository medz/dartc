part of 'io.dart';

final class _HttpRequest(
  final _ServerConnection _connection,
  @override final String method,
  @override final Uri uri,
  @override final _Headers headers,
  final _Body _content,
) extends Stream<Uint8List> implements HttpRequest {
  @override
  late final _HttpResponse response = _HttpResponse(this);

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _content._events.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  int get contentLength => switch (_content) {
    _PlainBody() => _length,
    _ => -1,
  };
  late final int _length = max(0, headers.contentLength);

  @override
  Uri get requestedUri {
    if (uri.hasScheme) return uri;
    final scheme =
        headers['x-forwarded-proto']?.first ??
        (_connection._socket is SecureSocket ? 'https' : 'http');
    final host =
        headers['x-forwarded-host']?.first ??
        headers[HttpHeaders.hostHeader]?.first ??
        '${_connection._server.address.host}:${_connection._server.port}';
    return Uri.parse('$scheme://$host').resolveUri(uri);
  }

  @override
  late final List<Cookie> cookies = _Cookie.readAll(
    headers[HttpHeaders.cookieHeader],
  );

  @override
  bool get persistentConnection => headers.persistentConnection;
  @override
  String get protocolVersion => '1.${headers._minor}';
  @override
  X509Certificate? get certificate => switch (_connection._socket) {
    final SecureSocket socket => socket.peerCertificate,
    _ => null,
  };
  @override
  HttpConnectionInfo? get connectionInfo => _connection._info;

  _HttpSession? _session;
  @override
  HttpSession get session {
    if (_session case final session? when !session._isOver) return session;
    return _session = _connection._server._sessions._of(cookies);
  }
}

final class _HttpResponse(final _HttpRequest _request)
    extends _OutgoingMessage
    implements HttpResponse {
  this
    : super(
        _Headers(_request.headers._minor, _request.headers._defaultPort),
        _MessageWriter(_request._connection._socket),
      ) {
    final server = _connection._server;
    _fields._unfolded = server.defaultResponseHeaders._unfolded;
    for (final MapEntry(:key, :value)
        in server.defaultResponseHeaders._fields.entries) {
      _fields._fields[key] = _Field(value.name)..values.addAll(value.values);
    }
    if (server.serverHeader case final name?) {
      _fields.set(HttpHeaders.serverHeader, name);
    }
    _fields.persistentConnection = _request.persistentConnection;
  }

  _ServerConnection get _connection => _request._connection;

  void _checkUnsent() {
    if (_isBegun || _isClosed) throw StateError('The head was sent');
  }

  @override
  int get statusCode => _status;
  var _status = HttpStatus.ok;
  @override
  set statusCode(int status) {
    _checkUnsent();
    _status = status;
  }

  String? _reason;
  @override
  String get reasonPhrase => _reason ?? _reasonOf(_status);
  @override
  set reasonPhrase(String reason) {
    _checkUnsent();
    _reason = _Headers._text(reason);
  }

  @override
  String get _startLine => 'HTTP/1.1 $statusCode $reasonPhrase';
  @override
  Encoding get _defaultEncoding => utf8;
  @override
  Encoding _unknownEncoding(String charset) => latin1;

  Timer? _limit;
  Duration? _deadline;
  @override
  Duration? get deadline => _deadline;
  @override
  set deadline(Duration? deadline) {
    _deadline = deadline;
    _limit?.cancel();
    _limit = deadline == null || _isClosed
        ? null
        : Timer(deadline, _connection._destroy);
  }

  @override
  _Framing _frame({required bool isEmpty}) {
    _fields.date ??= DateTime.now();
    if (_request._session case final session? when session._isNew) {
      cookies.add(Cookie(_Sessions._cookie, session.id)..path = '/');
    }
    for (final cookie in cookies) {
      _fields.add(HttpHeaders.setCookieHeader, cookie);
    }
    final connection = _connection;
    if (connection._asks || connection._server._isClosed) {
      persistentConnection = false;
    }
    if (_status < 200 || _status == HttpStatus.noContent) {
      _fields
        ..removeAll(HttpHeaders.contentLengthHeader)
        ..removeAll(HttpHeaders.transferEncodingHeader);
      return .none;
    }
    final isHead = _request.method == 'HEAD';
    return isHead || _status == HttpStatus.notModified
        ? .none
        : _frameBody(isEmpty: isEmpty);
  }

  /// Unless the answer is made from it, nobody will read the request now.
  @override
  void _started() => _request._content._skipUnread();

  @override
  RawZLibFilter? _makeFilter(_Framing framing) {
    if (framing != .chunks ||
        !_connection._server.autoCompress ||
        _fields[HttpHeaders.contentEncodingHeader] != null ||
        !_request.headers._has(HttpHeaders.acceptEncodingHeader, 'gzip')) {
      return null;
    }
    _fields.set(HttpHeaders.contentEncodingHeader, 'gzip');
    return .deflateFilter(gzip: true);
  }

  @override
  void _sent() {
    _limit?.cancel();
    _connection._answered();
  }

  @override
  bool get _hidesLoss => true;

  @override
  void _failed(Object error, StackTrace trace) {
    _limit?.cancel();
    _connection._destroy();
  }

  @override
  Future redirect(Uri location, {int status = HttpStatus.movedTemporarily}) {
    statusCode = status;
    headers.set(HttpHeaders.locationHeader, '$location');
    return close();
  }

  @override
  Future<Socket> detachSocket({bool writeHeaders = true}) async {
    _checkUnsent();
    final connection = _connection;
    connection
      .._limit?.cancel()
      .._server._connections.remove(connection);
    _limit?.cancel();
    if (writeHeaders) {
      for (final cookie in cookies) {
        _fields.add(HttpHeaders.setCookieHeader, cookie);
      }
    }
    await _writer.release(withHead: writeHeaders);
    return connection._detach();
  }

  @override
  HttpConnectionInfo? get connectionInfo => _request.connectionInfo;
}

/// What the RFCs call [status].
String _reasonOf(int status) => switch (status) {
  HttpStatus.continue_ => 'Continue',
  HttpStatus.switchingProtocols => 'Switching Protocols',
  HttpStatus.processing => 'Processing',
  HttpStatus.ok => 'OK',
  HttpStatus.created => 'Created',
  HttpStatus.accepted => 'Accepted',
  HttpStatus.nonAuthoritativeInformation => 'Non-Authoritative Information',
  HttpStatus.noContent => 'No Content',
  HttpStatus.resetContent => 'Reset Content',
  HttpStatus.partialContent => 'Partial Content',
  HttpStatus.multiStatus => 'Multi-Status',
  HttpStatus.alreadyReported => 'Already Reported',
  HttpStatus.imUsed => 'IM Used',
  HttpStatus.multipleChoices => 'Multiple Choices',
  HttpStatus.movedPermanently => 'Moved Permanently',
  HttpStatus.found => 'Found',
  HttpStatus.seeOther => 'See Other',
  HttpStatus.notModified => 'Not Modified',
  HttpStatus.useProxy => 'Use Proxy',
  HttpStatus.temporaryRedirect => 'Temporary Redirect',
  HttpStatus.permanentRedirect => 'Permanent Redirect',
  HttpStatus.badRequest => 'Bad Request',
  HttpStatus.unauthorized => 'Unauthorized',
  HttpStatus.paymentRequired => 'Payment Required',
  HttpStatus.forbidden => 'Forbidden',
  HttpStatus.notFound => 'Not Found',
  HttpStatus.methodNotAllowed => 'Method Not Allowed',
  HttpStatus.notAcceptable => 'Not Acceptable',
  HttpStatus.proxyAuthenticationRequired => 'Proxy Authentication Required',
  HttpStatus.requestTimeout => 'Request Timeout',
  HttpStatus.conflict => 'Conflict',
  HttpStatus.gone => 'Gone',
  HttpStatus.lengthRequired => 'Length Required',
  HttpStatus.preconditionFailed => 'Precondition Failed',
  HttpStatus.requestEntityTooLarge => 'Content Too Large',
  HttpStatus.requestUriTooLong => 'URI Too Long',
  HttpStatus.unsupportedMediaType => 'Unsupported Media Type',
  HttpStatus.requestedRangeNotSatisfiable => 'Range Not Satisfiable',
  HttpStatus.expectationFailed => 'Expectation Failed',
  HttpStatus.misdirectedRequest => 'Misdirected Request',
  HttpStatus.unprocessableEntity => 'Unprocessable Content',
  HttpStatus.locked => 'Locked',
  HttpStatus.failedDependency => 'Failed Dependency',
  HttpStatus.upgradeRequired => 'Upgrade Required',
  HttpStatus.preconditionRequired => 'Precondition Required',
  HttpStatus.tooManyRequests => 'Too Many Requests',
  HttpStatus.requestHeaderFieldsTooLarge => 'Request Header Fields Too Large',
  HttpStatus.unavailableForLegalReasons => 'Unavailable For Legal Reasons',
  HttpStatus.internalServerError => 'Internal Server Error',
  HttpStatus.notImplemented => 'Not Implemented',
  HttpStatus.badGateway => 'Bad Gateway',
  HttpStatus.serviceUnavailable => 'Service Unavailable',
  HttpStatus.gatewayTimeout => 'Gateway Timeout',
  HttpStatus.httpVersionNotSupported => 'HTTP Version Not Supported',
  HttpStatus.variantAlsoNegotiates => 'Variant Also Negotiates',
  HttpStatus.insufficientStorage => 'Insufficient Storage',
  HttpStatus.loopDetected => 'Loop Detected',
  HttpStatus.notExtended => 'Not Extended',
  HttpStatus.networkAuthenticationRequired => 'Network Authentication Required',
  _ => 'Status $status',
};

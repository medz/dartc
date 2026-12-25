part of 'io.dart';

final class _HttpServer(
  final _ServerSocketBase<Socket> _sockets, {
  required final bool isOwner,
}) extends Stream<HttpRequest> implements HttpServer {
  this {
    defaultResponseHeaders
      ..contentType = ContentType.text
      ..set('x-frame-options', 'SAMEORIGIN')
      ..set('x-content-type-options', 'nosniff')
      ..set('x-xss-protection', '1; mode=block');
  }

  @override
  final _Headers defaultResponseHeaders = _Headers(
    1,
    HttpClient.defaultHttpPort,
  );
  @override
  String? serverHeader;
  @override
  bool autoCompress = false;
  @override
  Duration? idleTimeout = const Duration(seconds: 120);

  final _connections = <_ServerConnection>{};
  final _sessions = _Sessions();
  var _isClosed = false;

  StreamSubscription<Socket>? _accepted;
  late final StreamController<HttpRequest> _requests = StreamController(
    onListen: () => _accepted = _sockets.listen(
      (socket) => _connections.add(_ServerConnection(this, socket).._rest()),
      onError: (Object error, StackTrace trace) {
        // Whoever speaks no TLS only hurts itself.
        if (error is! TlsException) _requests.addError(error, trace);
      },
      onDone: close,
    ),
    onPause: () => _accepted?.pause(),
    onResume: () => _accepted?.resume(),
    onCancel: close,
    sync: true,
  );

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _requests.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future close({bool force = false}) async {
    final isFirst = !_isClosed;
    _isClosed = true;
    for (final connection in _connections.toList()) {
      if (force) {
        connection._destroy();
      } else if (connection._response == null) {
        connection._finish();
      }
    }
    if (!isFirst) return;
    _sessions._close();
    final stopped = isOwner ? _sockets.close() : _accepted?.cancel();
    _requests.close().ignore();
    await stopped;
  }

  _ServerSocketBase<Socket> get _open =>
      _isClosed ? throw const HttpException('The server is closed') : _sockets;

  @override
  int get port => _open.port;
  @override
  InternetAddress get address => _open.address;
  @override
  set sessionTimeout(int timeout) =>
      _sessions._timeout = Duration(seconds: timeout);

  @override
  HttpConnectionsInfo connectionsInfo() {
    final info = HttpConnectionsInfo()..total = _connections.length;
    for (final connection in _connections) {
      if (connection._isClosing) info.closing++;
      connection._isClosing || connection._response != null
          ? info.active++
          : info.idle++;
    }
    return info;
  }
}

final class _ServerConnection(final _HttpServer _server, super._socket)
    extends _HttpConnection {
  this {
    // Writing tells of errors.
    _socket.done.ignore();
  }

  /// The answer that is not finished.
  _HttpResponse? _response;

  /// Whether another request can follow.
  var _isPersistent = true;
  var _isClosing = false;

  /// Whether the peer wants to know that the body is welcome before it sends
  /// it.
  var _asks = false;

  Timer? _limit;

  /// How long a peer has to notice that the connection ends.
  static const _farewell = Duration(seconds: 2);

  late final HttpConnectionInfo? _info = _infoOf(_socket);

  /// Waits for a request.
  void _rest() {
    _isBusy = false;
    if (_server.idleTimeout case final limit?) {
      _limit = Timer(limit, _destroy);
    }
    _read();
  }

  @override
  void _received(String line, _Headers headers) {
    final parts = line.split(' ');
    final hosts = headers._fields[HttpHeaders.hostHeader]?.values;
    if (parts.length != 3 ||
        !_isToken(parts[0]) ||
        hosts?.length != 1 && (hosts != null || headers._minor > 0)) {
      throw const HttpException('Invalid request');
    }
    final Uri uri;
    try {
      uri = Uri.parse(parts[0] == 'CONNECT' ? '//${parts[1]}' : parts[1]);
    } on FormatException {
      throw const HttpException('Invalid request target');
    }
    final body = _HttpConnection._bodyOf(headers, isRequest: true);
    _limit?.cancel();
    _isBusy = true;
    _isPersistent = headers.persistentConnection;
    _asks =
        headers._minor > 0 &&
        headers._has(HttpHeaders.expectHeader, '100-continue');
    _expect(body);
    if (_asks) {
      body._events.onListen = () {
        _welcome();
        _read();
      };
    }
    final request = _HttpRequest(this, parts[0], uri, headers, body);
    _response = request.response;
    _server._requests.add(request);
  }

  void _welcome() {
    if (!_asks || _response!._isBegun) return;
    _asks = false;
    _socket.write('HTTP/1.1 100 Continue\r\n\r\n');
  }

  @override
  void _refused(HttpException failure) {
    _isPersistent = false;
    if (_body case final body?) {
      _body = null;
      _isBusy = true;
      body._fail(failure, StackTrace.current);
      return _proceed();
    }
    _socket.write(
      'HTTP/1.1 400 Bad Request\r\n'
      'content-length: 0\r\n'
      'connection: close\r\n\r\n',
    );
    _finish();
  }

  @override
  void _bodyEnded() => _proceed();

  /// The response is written.
  void _answered() {
    _isPersistent &= _response!.persistentConnection;
    _response = null;
    _proceed();
  }

  void _proceed() {
    if (_response != null || _isClosing) return;
    if (!_isPersistent || _asks || _isAtEnd || _server._isClosed) {
      return _finish();
    }
    if (_body == null) _rest();
  }

  /// Ends the connection, but not before the peer has all.
  void _finish() {
    if (_isClosing) return;
    _isClosing = true;
    _limit?.cancel();
    _limit = Timer(_farewell, _destroy);
    _input.onData((_) {});
    while (_input.isPaused) {
      _input.resume();
    }
    final closed = _socket.close();
    if (_isAtEnd) closed.whenComplete(_destroy).ignore();
  }

  @override
  void _gone([Object? error, StackTrace? trace]) {
    if (error != null || _isClosing) return _destroy();
    final response = _response;
    if (response == null) return _finish();
    // Nobody waits for an answer to a part of a request.
    if (!response._isBegun && _body?._isOver == false) _destroy();
  }

  void _destroy() {
    _limit?.cancel();
    _server._connections.remove(this);
    _body?._fail(
      const HttpException('The connection was closed'),
      StackTrace.current,
    );
    _body = null;
    _response?._writer.lose(const SocketException.closed());
    _socket.destroy();
  }
}

final class const _HttpConnectionInfo(
  @override final InternetAddress remoteAddress,
  @override final int remotePort,
  @override final int localPort,
) implements HttpConnectionInfo;

HttpConnectionInfo? _infoOf(Socket socket) {
  try {
    return _HttpConnectionInfo(
      socket.remoteAddress,
      socket.remotePort,
      socket.port,
    );
  } on SocketException {
    return null;
  }
}

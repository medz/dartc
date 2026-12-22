part of 'io.dart';

/// Where a connection leads to. A request without TLS leaves its server to a
/// proxy.
typedef _Place = ({bool isSecure, String host, int port, _Proxy? proxy});

final class _ClientConnection(
  final _HttpClient _client,
  final _Place _place,
  super._socket,
) extends _HttpConnection {
  this {
    // Writing tells of errors.
    _socket.done.ignore();
    _isBusy = true;
    _read();
  }

  late final HttpConnectionInfo? _info = _infoOf(_socket);

  /// The request that waits for its answer.
  _HttpClientRequest? _request;

  // What is left to do before another request can follow.
  var _isSent = false;
  var _isRead = false;
  var _isPersistent = true;
  var _isDestroyed = false;

  /// Ends the connection when nobody needs it for too long.
  Timer? _limit;

  void _begin(_HttpClientRequest request) {
    _limit?.cancel();
    _request = request;
    _isSent = _isRead = _isBusy = false;
  }

  void _rest() {
    _limit = Timer(_client.idleTimeout, _destroy);
  }

  @override
  void _received(String line, _Headers headers) {
    final request = _request!;
    final digits = line.length >= 12 && line[8] == ' '
        ? _HttpConnection._number(line.substring(9, 12))
        : null;
    if (digits == null || line.length > 12 && line[12] != ' ') {
      throw const HttpException('Invalid status line');
    }
    // Others are on the way to an answer.
    if (digits < 200 && digits != HttpStatus.switchingProtocols) return;
    final isEmpty =
        digits < 200 ||
        digits == HttpStatus.noContent ||
        digits == HttpStatus.notModified ||
        request.method == 'HEAD' ||
        request._isTunnel && digits < 300;
    final body = isEmpty
        ? _PlainBody(0)
        : _HttpConnection._bodyOf(headers, isRequest: false);
    _isBusy = true;
    _request = null;
    _isPersistent =
        headers.persistentConnection &&
        request.persistentConnection &&
        (body is _ChunkedBody || (body as _PlainBody)._left >= 0);
    final isHandedOver = digits < 200 || request._isTunnel && digits < 300;
    if (isHandedOver) {
      body._events.close();
    } else {
      _expect(body);
      // What nobody wants could be endless.
      body._events.onCancel = () {
        if (identical(_body, body)) _destroy();
      };
    }
    request._answered(
      _HttpClientResponse(
        request,
        digits,
        line.length > 13 ? line.substring(13) : '',
        headers,
        body,
      ),
    );
  }

  @override
  void _refused(HttpException failure) {
    _body?._fail(failure, StackTrace.current);
    _request?._writer._fail(failure, StackTrace.current);
    _destroy();
  }

  @override
  void _gone([Object? error, StackTrace? trace]) {
    _request?._writer._fail(
      error ?? const HttpException('The connection closed without an answer'),
      trace ?? StackTrace.current,
    );
    _destroy();
  }

  @override
  void _bodyEnded() {
    _isRead = true;
    _proceed();
  }

  void _requestSent() {
    _isSent = true;
    _proceed();
  }

  void _proceed() {
    if (!_isSent || !_isRead || _isDestroyed) return;
    if (!_isPersistent || _isAtEnd || _client._isClosed) return _destroy();
    _client._release(this);
  }

  /// Leaves the socket to somebody else.
  void _forget() {
    _limit?.cancel();
    if (_isDestroyed) return;
    _isDestroyed = true;
    _client._remove(this);
  }

  void _destroy() {
    _forget();
    _body?._fail(
      const HttpException('The connection was closed'),
      StackTrace.current,
    );
    _body = null;
    _socket.destroy();
  }
}

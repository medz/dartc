part of 'io.dart';

/// A socket that takes connections and makes them secure.
class SecureServerSocket._(final RawSecureServerSocket _raw)
    extends Stream<SecureSocket>
    implements _ServerSocketBase<SecureSocket> {
  /// Listens at [address], an [InternetAddress] or its numbers. With [port] 0
  /// the system chooses one. The certificate and key are those of [context].
  /// Throws a [TlsException] if the system has no TLS with what this asks for:
  /// servers on macOS have no TLS 1.3. They have no support for ALPN either, so
  /// no protocol is selected there.
  static Future<SecureServerSocket> bind(
    dynamic address,
    int port,
    SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  }) async => ._(
    await RawSecureServerSocket.bind(
      address,
      port,
      context,
      backlog: backlog,
      v6Only: v6Only,
      requestClientCertificate: requestClientCertificate,
      requireClientCertificate: requireClientCertificate,
      supportedProtocols: supportedProtocols,
      shared: shared,
    ),
  );

  @override
  StreamSubscription<SecureSocket> listen(
    void Function(SecureSocket socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _raw
      .map(_SecureSocket.new)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  int get port => _raw.port;
  @override
  InternetAddress get address => _raw.address;

  @override
  Future<SecureServerSocket> close() async {
    await _raw.close();
    return this;
  }
}

/// Like [SecureServerSocket], for connections that do nothing by themselves.
class RawSecureServerSocket._(
  final RawServerSocket _raw,
  final SecurityContext? _context,
  final bool requestClientCertificate,
  final bool requireClientCertificate,
  final List<String>? supportedProtocols,
) extends Stream<RawSecureSocket> {
  /// Listens at [address], an [InternetAddress] or its numbers. With [port] 0
  /// the system chooses one. The certificate and key are those of [context].
  /// Throws a [TlsException] if the system has no TLS with what this asks for:
  /// servers on macOS have no TLS 1.3. They have no support for ALPN either, so
  /// no protocol is selected there.
  static Future<RawSecureServerSocket> bind(
    dynamic address,
    int port,
    SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  }) async {
    final request = _serverRequest(
      context,
      supportedProtocols,
      requestsCertificate: requestClientCertificate,
      requiresCertificate: requireClientCertificate,
    );
    _SecurityContext._of(context)._libraryFor(request);
    return ._(
      await RawServerSocket.bind(
        address,
        port,
        backlog: backlog,
        v6Only: v6Only,
        shared: shared,
      ),
      context,
      requestClientCertificate,
      requireClientCertificate,
      supportedProtocols,
    );
  }

  StreamSubscription<RawSocket>? _accepted;

  late final StreamController<RawSecureSocket> _controller = StreamController(
    onListen: () => _accepted = _raw.listen(
      _secure,
      onError: _controller.addError,
      onDone: _controller.close,
    ),
    onPause: () => _accepted!.pause(),
    onResume: () => _accepted!.resume(),
    onCancel: () => _accepted!.cancel(),
    sync: true,
  );

  /// Whoever fails is told to the listener, and the others go on.
  Future<void> _secure(RawSocket socket) async {
    try {
      final secure = await RawSecureSocket.secureServer(
        socket,
        _context,
        requestClientCertificate: requestClientCertificate,
        requireClientCertificate: requireClientCertificate,
        supportedProtocols: supportedProtocols,
      );
      // The server can be closed by now.
      if (_controller.isClosed || !_controller.hasListener) {
        await secure.close();
      } else {
        _controller.add(secure);
      }
    } on IOException catch (error, trace) {
      if (!_controller.isClosed && _controller.hasListener) {
        _controller.addError(error, trace);
      }
    }
  }

  @override
  StreamSubscription<RawSecureSocket> listen(
    void Function(RawSecureSocket s)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  int get port => _raw.port;
  InternetAddress get address => _raw.address;

  Future<RawSecureServerSocket> close() async {
    await _raw.close();
    return this;
  }
}

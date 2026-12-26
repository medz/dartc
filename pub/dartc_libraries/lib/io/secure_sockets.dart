part of 'io.dart';

/// Decides about a certificate that is not trusted for a host and port.
typedef BadCertificateCallback = bool Function(
  X509Certificate cert,
  String host,
  int port,
);

/// A [Socket] whose bytes nobody else can read or change.
///
/// Many programs end a connection without saying so in it, and then this ends as
/// any other. Whoever has to know whether somebody cut the connection needs a
/// protocol that tells how much there is.
abstract interface class SecureSocket._() implements Socket {
  /// Connects to [host] and checks its certificate with [context].
  ///
  /// [onBadCertificate] decides about one that is not trusted. [keyLog] gets the
  /// keys in the format of NSS. The two sides choose one of
  /// [supportedProtocols], of which the first is the best.
  static Future<SecureSocket> connect(
    dynamic host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
    Duration? timeout,
  }) => RawSecureSocket.connect(
    host,
    port,
    context: context,
    onBadCertificate: onBadCertificate,
    keyLog: keyLog,
    supportedProtocols: supportedProtocols,
    timeout: timeout,
  ).then(_SecureSocket.new);

  /// Like [connect], for those who may give up.
  static Future<ConnectionTask<SecureSocket>> startConnect(
    dynamic host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    final task = await RawSecureSocket.startConnect(
      host,
      port,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
    );
    return ConnectionTask._(task.socket.then(_SecureSocket.new), task.cancel);
  }

  /// Makes the connection of [socket] secure, as the side of the client. From
  /// then on only the result can be used.
  static Future<SecureSocket> secure(
    Socket socket, {
    dynamic host,
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    final (raw, subscription) = (socket as _Socket)._detach();
    return _SecureSocket(
      await RawSecureSocket.secure(
        raw,
        subscription: subscription,
        host: host,
        context: context,
        onBadCertificate: onBadCertificate,
        keyLog: keyLog,
        supportedProtocols: supportedProtocols,
      ),
    );
  }

  /// Makes the connection of [socket] secure, as the side of the server. The
  /// other side already sent [bufferedData].
  static Future<SecureSocket> secureServer(
    Socket socket,
    SecurityContext? context, {
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  }) async {
    final (raw, subscription) = (socket as _Socket)._detach();
    return _SecureSocket(
      await RawSecureSocket.secureServer(
        raw,
        context,
        subscription: subscription,
        bufferedData: bufferedData,
        requestClientCertificate: requestClientCertificate,
        requireClientCertificate: requireClientCertificate,
        supportedProtocols: supportedProtocols,
      ),
    );
  }

  /// The certificate of the other side, or null if a client has none.
  X509Certificate? get peerCertificate;

  /// The protocol that both sides chose, or null.
  String? get selectedProtocol;

  /// Does nothing.
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  });
}

/// A [RawSocket] whose bytes nobody else can read or change.
abstract interface class RawSecureSocket() implements RawSocket {
  /// Connects to [host] and checks its certificate with [context].
  static Future<RawSecureSocket> connect(
    dynamic host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
    Duration? timeout,
  }) async {
    final task = await startConnect(
      host,
      port,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
    );
    if (timeout == null) return task.socket;
    final limit = Timer(timeout, task.cancel);
    return task.socket.whenComplete(limit.cancel);
  }

  /// Like [connect], for those who may give up.
  static Future<ConnectionTask<RawSecureSocket>> startConnect(
    dynamic host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    final request = _clientRequest(
      host,
      context,
      onBadCertificate,
      keyLog,
      supportedProtocols,
    );
    final connecting = _Connecting(host, port, null, 0, null);
    _RawSecureSocket? secure;
    final socket = connecting.result.then((raw) {
      secure = _RawSecureSocket(
        raw,
        context,
        request,
        host is String ? host : null,
      );
      return secure!._handshake.future;
    });
    return ConnectionTask._(socket, () {
      connecting.cancel();
      secure?._giveUp();
    });
  }

  /// Makes the connection of [socket] secure, as the side of the client. Takes
  /// over its [subscription].
  static Future<RawSecureSocket> secure(
    RawSocket socket, {
    StreamSubscription<RawSocketEvent>? subscription,
    dynamic host,
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async => _RawSecureSocket(
    socket,
    context,
    _clientRequest(
      host ?? socket.remoteAddress,
      context,
      onBadCertificate,
      keyLog,
      supportedProtocols,
    ),
    host is String ? host : null,
    subscription,
  )._handshake.future;

  /// Makes the connection of [socket] secure, as the side of the server. Takes
  /// over its [subscription]. The other side already sent [bufferedData].
  static Future<RawSecureSocket> secureServer(
    RawSocket socket,
    SecurityContext? context, {
    StreamSubscription<RawSocketEvent>? subscription,
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  }) async => _RawSecureSocket(
    socket,
    context,
    _serverRequest(
      context,
      supportedProtocols,
      requestsCertificate: requestClientCertificate,
      requiresCertificate: requireClientCertificate,
    ),
    null,
    subscription,
    bufferedData,
  )._handshake.future;

  /// Does nothing.
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  });

  /// The certificate of the other side, or null if a client has none.
  X509Certificate? get peerCertificate;

  /// The protocol that both sides chose, or null.
  String? get selectedProtocol;
}

TlsRequest _serverRequest(
  SecurityContext? context,
  List<String>? protocols, {
  required bool requestsCertificate,
  required bool requiresCertificate,
}) => TlsRequest(
  protocols: _protocolsOf(context, protocols, isServer: true),
  requestsCertificate: requestsCertificate,
  requiresCertificate: requiresCertificate,
);

TlsRequest _clientRequest(
  Object? host,
  SecurityContext? context,
  bool Function(X509Certificate certificate)? onBadCertificate,
  void Function(String line)? keyLog,
  List<String>? protocols,
) => TlsRequest(
  host: switch (host) {
    final InternetAddress address => address.host,
    final String name => name,
    _ => throw ArgumentError.value(host, 'host'),
  },
  protocols: _protocolsOf(context, protocols, isServer: false),
  acceptsAnyway: onBadCertificate == null
      ? null
      : (der) => onBadCertificate(_Certificate(Certificate(der))),
  // A failure of the log is for the zone, and the handshake goes on.
  keyLog: keyLog == null
      ? null
      : (line) {
          try {
            keyLog(line);
          } catch (error, stackTrace) {
            Zone.current.handleUncaughtError(error, stackTrace);
          }
        },
);

List<String> _protocolsOf(
  SecurityContext? context,
  List<String>? protocols, {
  required bool isServer,
}) => protocols != null
    ? _checkProtocols(protocols)
    : (context as _SecurityContext?)?._protocols[isServer] ?? const [];

/// [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301#section-3.1)
List<String> _checkProtocols(List<String> protocols) {
  // More does not reach the other side.
  const most = (1 << 13) - 1;
  var size = 0;
  for (final protocol in protocols) {
    final length = utf8.encode(protocol).length;
    if (length == 0 || length > 255) {
      throw ArgumentError.value(protocol, 'protocols', 'Not 1 to 255 bytes');
    }
    size += 1 + length;
  }
  if (size > most) {
    throw ArgumentError.value(protocols, 'protocols', 'Too many');
  }
  return [...protocols];
}

final class _SecureSocket(RawSecureSocket super.raw)
    extends _Socket
    implements SecureSocket {
  RawSecureSocket get _secure => _raw as RawSecureSocket;

  @override
  X509Certificate? get peerCertificate => _secure.peerCertificate;
  @override
  String? get selectedProtocol => _secure.selectedProtocol;

  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
}

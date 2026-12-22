part of 'io.dart';

/// Decides about a certificate that is not trusted for a host and port.
typedef BadCertificateCallback = bool Function(
  X509Certificate cert,
  String host,
  int port,
);

abstract interface class SecureSocket._() implements Socket {
  external static Future<SecureSocket> connect(
    host,
    int port, {
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
    Duration? timeout,
  });
  external static Future<ConnectionTask<SecureSocket>> startConnect(
    host,
    int port, {
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
  });
  external static Future<SecureSocket> secure(
    Socket socket, {
    host,
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
  });
  external static Future<SecureSocket> secureServer(
    Socket socket,
    SecurityContext? context, {
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  });
  X509Certificate? get peerCertificate;
  String? get selectedProtocol;
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  });
}

abstract interface class RawSecureSocket() implements RawSocket {
  external static Future<RawSecureSocket> connect(
    host,
    int port, {
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
    Duration? timeout,
  });
  external static Future<ConnectionTask<RawSecureSocket>> startConnect(
    host,
    int port, {
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
  });
  external static Future<RawSecureSocket> secure(
    RawSocket socket, {
    StreamSubscription<RawSocketEvent>? subscription,
    host,
    SecurityContext? context,
    bool onBadCertificate(X509Certificate certificate)?,
    void keyLog(String line)?,
    List<String>? supportedProtocols,
  });
  external static Future<RawSecureSocket> secureServer(
    RawSocket socket,
    SecurityContext? context, {
    StreamSubscription<RawSocketEvent>? subscription,
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  });
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  });
  X509Certificate? get peerCertificate;
  String? get selectedProtocol;
}

class SecureServerSocket._()
    extends Stream<SecureSocket>
    implements _ServerSocketBase<SecureSocket> {
  external static Future<SecureServerSocket> bind(
    address,
    int port,
    SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  });
  external StreamSubscription<SecureSocket> listen(
    void onData(SecureSocket socket)?, {
    Function? onError,
    void onDone()?,
    bool? cancelOnError,
  });
  external int get port;
  external InternetAddress get address;
  external Future<SecureServerSocket> close();
}

class RawSecureServerSocket._(
  final bool requestClientCertificate,
  final bool requireClientCertificate,
  final List<String>? supportedProtocols,
) extends Stream<RawSecureSocket> {
  external static Future<RawSecureServerSocket> bind(
    address,
    int port,
    SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  });
  external StreamSubscription<RawSecureSocket> listen(
    void onData(RawSecureSocket s)?, {
    Function? onError,
    void onDone()?,
    bool? cancelOnError,
  });
  external int get port;
  external InternetAddress get address;
  external Future<RawSecureServerSocket> close();
}

abstract interface class X509Certificate._() {
  Uint8List get der;
  String get pem;
  Uint8List get sha1;
  String get subject;
  String get issuer;
  DateTime get startValidity;
  DateTime get endValidity;
}

/// A secure connection failed.
class const TlsException._(
  final String type,
  final String message,
  final OSError? osError,
) implements IOException {
  const new([String message = '', OSError? osError])
    : this._('TlsException', message, osError);

  @override
  String toString() =>
      _describe(type, message, null) + (osError == null ? '' : ' ($osError)');
}

/// The two sides did not agree on a secure connection.
class const HandshakeException([String message = '', OSError? osError])
    extends TlsException {
  this : super._('HandshakeException', message, osError);
}

/// The certificate of the other side is not trusted.
class const CertificateException([String message = '', OSError? osError])
    extends TlsException {
  this : super._('CertificateException', message, osError);
}

/// A version of TLS.
class const TlsProtocolVersion._(final String _name) {
  static const tls1_2 = TlsProtocolVersion._('TLS 1.2');
  static const tls1_3 = TlsProtocolVersion._('TLS 1.3');

  @override
  String toString() => _name;
}

abstract final class SecurityContext {
  external factory({bool withTrustedRoots = false});
  external static SecurityContext get defaultContext;
  void usePrivateKey(String file, {String? password});
  void usePrivateKeyBytes(List<int> keyBytes, {String? password});
  void setTrustedCertificates(String file, {String? password});
  void setTrustedCertificatesBytes(List<int> certBytes, {String? password});
  void useCertificateChain(String file, {String? password});
  void useCertificateChainBytes(List<int> chainBytes, {String? password});
  void setClientAuthorities(String file, {String? password});
  void setClientAuthoritiesBytes(List<int> authCertBytes, {String? password});
  @deprecated
  external static bool get alpnSupported;
  void setAlpnProtocols(List<String> protocols, bool isServer);
  abstract bool allowLegacyUnsafeRenegotiation;
  abstract TlsProtocolVersion minimumTlsProtocolVersion;
}

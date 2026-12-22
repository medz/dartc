part of 'io.dart';

/// The certificate of one side of a connection.
abstract interface class X509Certificate._() {
  Uint8List get der;

  /// The bytes as text between two lines that tell what they are.
  String get pem;

  /// The digest that is used as a fingerprint.
  Uint8List get sha1;

  /// The name of the owner, like `/C=DE/CN=example`.
  String get subject;
  String get issuer;
  DateTime get startValidity;
  DateTime get endValidity;
}

final class _Certificate(final Certificate _certificate)
    implements X509Certificate {
  static _Certificate? _of(Uint8List? der) =>
      der == null ? null : _Certificate(Certificate(der));

  @override
  Uint8List get der => _certificate.der;

  @override
  String get pem {
    final text = base64.encode(der);
    return [
      '-----BEGIN CERTIFICATE-----',
      for (var i = 0; i < text.length; i += 64)
        text.substring(i, min(i + 64, text.length)),
      '-----END CERTIFICATE-----',
      '',
    ].join('\n');
  }

  @override
  Uint8List get sha1 => digests.sha1(der);
  @override
  String get subject => _certificate.subject;
  @override
  String get issuer => _certificate.issuer;
  @override
  DateTime get startValidity => _certificate.start;
  @override
  DateTime get endValidity => _certificate.end;
}

/// A secure connection failed.
class const TlsException._(
  final String type,
  final String message,
  final OSError? osError,
) implements IOException {
  const new([String message = '', OSError? osError])
    : this._('TlsException', message, osError);

  /// The exception for what went wrong before or while the two sides agree.
  static TlsException _handshake(TlsFailure failure) => failure.isDistrust
      ? CertificateException(failure.message, _reason(failure))
      : HandshakeException(failure.message, _reason(failure));

  static TlsException _of(TlsFailure failure) =>
      TlsException(failure.message, _reason(failure));

  static OSError? _reason(TlsFailure failure) =>
      failure.code == 0 ? null : OSError(failure.reason, failure.code);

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

/// The keys and certificates of one side of secure connections, and those that
/// it trusts. They come from PEM or PKCS #12.
abstract final class SecurityContext {
  /// A context that trusts nobody, or those whom the system trusts.
  factory({bool withTrustedRoots = false}) =>
      _SecurityContext(withTrustedRoots);

  static final SecurityContext _default = SecurityContext(
    withTrustedRoots: true,
  );

  /// The context for whoever names none.
  static SecurityContext get defaultContext => _default;

  /// Uses the private key in [file] for the certificate of this side.
  void usePrivateKey(String file, {String? password});
  void usePrivateKeyBytes(List<int> keyBytes, {String? password});

  /// Trusts the certificates in [file] too.
  void setTrustedCertificates(String file, {String? password});
  void setTrustedCertificatesBytes(List<int> certBytes, {String? password});

  /// Uses the certificates in [file] for this side.
  void useCertificateChain(String file, {String? password});
  void useCertificateChainBytes(List<int> chainBytes, {String? password});

  /// Tells clients whose certificates a server takes.
  void setClientAuthorities(String file, {String? password});
  void setClientAuthoritiesBytes(List<int> authCertBytes, {String? password});

  @deprecated
  static bool get alpnSupported => true;

  /// The protocols of servers or clients that name none themselves.
  void setAlpnProtocols(List<String> protocols, bool isServer);

  /// Whether a client lets the server begin the handshake anew.
  abstract bool allowLegacyUnsafeRenegotiation;

  /// The oldest version that connections can have.
  abstract TlsProtocolVersion minimumTlsProtocolVersion;
}

final class _SecurityContext(final bool _hasRoots) implements SecurityContext {
  static _SecurityContext _of(SecurityContext? context) =>
      (context ?? SecurityContext.defaultContext) as _SecurityContext;

  Uint8List? _key;
  List<Uint8List> _chain = const [];
  final _trusted = <Uint8List>[];
  List<Uint8List> _authorities = const [];
  final _protocols = <bool, List<String>>{};

  TlsIdentity? _current;

  /// Does [read] and forgets what depends on the old contents.
  T _load<T>(T Function() read) {
    _current = null;
    try {
      return read();
    } on TlsFailure catch (failure) {
      throw TlsException._of(failure);
    }
  }

  static List<PemPart> _pem(List<int> data) =>
      PemPart.parse(latin1.decode(_bytesFrom(data, 0, data.length)));

  static List<Uint8List> _certificates(List<int> data, String? password) {
    final parts = _pem(data);
    final certificates = parts.isEmpty
        ? _bundle(data, password).$1
        : [
            for (final part in parts)
              if (part.label.endsWith('CERTIFICATE')) part.data,
          ];
    if (certificates.isEmpty) throw const TlsFailure('No certificates');
    // Damaged ones are found here.
    for (final der in certificates) {
      Certificate(der).subject;
    }
    return certificates;
  }

  static (List<Uint8List>, Uint8List?) _bundle(
    List<int> data,
    String? password,
  ) => TlsLibrary.instance.readBundle(
    _bytesFrom(data, 0, data.length),
    password ?? '',
  );

  static Uint8List _privateKey(List<int> data, String? password) {
    final parts = _pem(data);
    final key = parts.isEmpty
        ? _bundle(data, password).$2
        : switch (parts
              .where((part) => part.label.endsWith('PRIVATE KEY'))
              .firstOrNull) {
            null => null,
            final part when part.isEncrypted => TlsLibrary.instance.decryptKey(
              part,
              password ?? '',
            ),
            final part => part.data,
          };
    return key ?? (throw const TlsFailure('No private key'));
  }

  @override
  void usePrivateKey(String file, {String? password}) =>
      usePrivateKeyBytes(File(file).readAsBytesSync(), password: password);

  @override
  void usePrivateKeyBytes(List<int> keyBytes, {String? password}) =>
      _key = _load(() => _privateKey(keyBytes, password));

  @override
  void setTrustedCertificates(String file, {String? password}) =>
      setTrustedCertificatesBytes(
        File(file).readAsBytesSync(),
        password: password,
      );

  @override
  void setTrustedCertificatesBytes(List<int> certBytes, {String? password}) =>
      _trusted.addAll(_load(() => _certificates(certBytes, password)));

  @override
  void useCertificateChain(String file, {String? password}) =>
      useCertificateChainBytes(
        File(file).readAsBytesSync(),
        password: password,
      );

  @override
  void useCertificateChainBytes(List<int> chainBytes, {String? password}) =>
      _chain = _load(
        () => Certificate.chainOf(_certificates(chainBytes, password)),
      );

  @override
  void setClientAuthorities(String file, {String? password}) =>
      setClientAuthoritiesBytes(
        File(file).readAsBytesSync(),
        password: password,
      );

  @override
  void setClientAuthoritiesBytes(List<int> authCertBytes, {String? password}) =>
      _authorities = _load(() => _certificates(authCertBytes, password));

  @override
  void setAlpnProtocols(List<String> protocols, bool isServer) =>
      _protocols[isServer] = _checkProtocols(protocols);

  @override
  bool allowLegacyUnsafeRenegotiation = false;

  @override
  TlsProtocolVersion minimumTlsProtocolVersion = .tls1_2;

  /// The library of the system that has what [request] needs. Throws a
  /// [TlsException] if there is none.
  TlsLibrary _libraryFor(TlsRequest request) {
    try {
      return TlsLibrary.choose(_identity, request);
    } on TlsFailure catch (failure) {
      throw TlsException._of(failure);
    }
  }

  /// What new connections use. It is made anew once something changed.
  TlsIdentity get _identity {
    final current = _current;
    if (current != null &&
        current.needsTls13 == (minimumTlsProtocolVersion == .tls1_3) &&
        current.allowsRenegotiation == allowLegacyUnsafeRenegotiation) {
      return current;
    }
    return _current = TlsIdentity(
      chain: _chain,
      key: _key,
      trusted: [..._trusted],
      withSystemRoots: _hasRoots,
      authorities: _authorities,
      needsTls13: minimumTlsProtocolVersion == .tls1_3,
      allowsRenegotiation: allowLegacyUnsafeRenegotiation,
    );
  }
}

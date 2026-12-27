/// Why a connection cannot be trusted.
library;

/// What TLS tells the other side about a failure.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-6)
enum Alert(final int code) {
  /// Nothing more follows, which is no failure.
  closeNotify(0),
  unexpectedMessage(10),
  badRecordMac(20),
  recordOverflow(22),
  handshakeFailure(40),
  badCertificate(42),
  unsupportedCertificate(43),
  certificateRevoked(44),

  /// Or not valid yet.
  certificateExpired(45),
  certificateUnknown(46),
  illegalParameter(47),
  unknownCa(48),
  accessDenied(49),
  decodeError(50),
  decryptError(51),
  protocolVersion(70),
  insufficientSecurity(71),
  internalError(80),
  inappropriateFallback(86),

  /// What [closeNotify] follows, and no failure.
  userCanceled(90),

  /// Only in TLS 1.2, where it is no failure.
  noRenegotiation(100),
  missingExtension(109),
  unsupportedExtension(110),
  unrecognizedName(112),
  badCertificateStatusResponse(113),
  unknownPskIdentity(115),
  certificateRequired(116),
  generalError(117),
  noApplicationProtocol(120);

  @override
  String toString() => name;
}

/// The end of a connection that cannot be secure.
final class const TlsFailure(final Alert alert, final String message)
    implements Exception {
  @override
  String toString() => 'TlsFailure: $message';
}

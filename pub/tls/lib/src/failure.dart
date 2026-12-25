/// Why a connection cannot be trusted.
library;

/// What TLS tells the other side about a failure.
/// [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446#section-6.2)
enum Alert(final int code) {
  badCertificate(42),
  unsupportedCertificate(43),

  /// Or not valid yet.
  certificateExpired(45),
  unknownCa(48),
}

/// The end of a connection that cannot be secure.
final class const TlsFailure(final Alert alert, final String message)
    implements Exception {
  @override
  String toString() => 'TlsFailure: $message';
}

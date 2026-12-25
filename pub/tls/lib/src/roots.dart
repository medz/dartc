/// Whom a client trusts.
library;

import 'dart:convert';

import 'certificate.dart';
import 'pem.dart';

/// Those who may vouch for the certificate of a server, or for others who do.
final class TlsRoots(final List<Certificate> certificates) {
  /// The certificates in [text], in the format that begins with
  /// `-----BEGIN CERTIFICATE-----`. That can be the one of a server itself.
  ///
  /// Throws a `TlsFailure` if one of them is damaged.
  factory pem(String text) => TlsRoots(certificatesIn(utf8.encode(text)));
}

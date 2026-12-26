import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/trust.dart';

import 'support/vectors.dart';

void main() {
  test('the chains of x509-limbo', () {
    final differences = {
      for (final MapEntry(key: why, value: ids) in _differences.entries)
        for (final id in ids) id: why,
    };
    final wrong = <String>[];
    var judged = 0;
    for (final vector in limbo()) {
      final id = vector['id'] as String;
      if (vector['validation_kind'] != 'SERVER') continue;
      judged++;
      final failure = _judge(vector);
      final agrees =
          (failure == null) == (vector['expected_result'] == 'SUCCESS');
      if (agrees == differences.containsKey(id)) wrong.add('$id: $failure');
    }
    expect(wrong, isEmpty);
    expect(judged, 9800);
  });
}

TlsFailure? _judge(Map<String, Object?> vector) {
  final time = vector['validation_time'] as String?;
  final name = vector['expected_peer_name'] as Map<String, Object?>?;
  try {
    return judgeServer(
      Certificate(certificatesOf([vector['peer_certificate']]).single),
      _read(vector['untrusted_intermediates']),
      _read(vector['trusted_certs']),
      host: name?['value'] as String? ?? 'example.com',
      now: (time == null ? DateTime.utc(2026) : DateTime.parse(time))
          .microsecondsSinceEpoch,
    );
  } on TlsFailure catch (failure) {
    return failure;
  }
}

/// The certificates of [chain] that are well formed.
List<Certificate> _read(Object? chain) {
  final result = <Certificate>[];
  for (final bytes in certificatesOf(chain)) {
    try {
      result.add(.new(bytes));
    } on TlsFailure {
      // The path has to do without it.
    }
  }
  return result;
}

/// Where the judgment is not that of x509-limbo, and why.
const _differences = {
  'TLS needs a key that may sign, by section 4.4.2.2 of RFC 8446.': [
    'pathlen::validation-ignores-pathlen-in-leaf',
    'rfc5280::ca-as-leaf',
  ],
  'Nobody can choose the length of a chain.': [
    'pathlen::max-chain-depth-0-exhausted',
    'pathlen::max-chain-depth-1-exhausted',
  ],
  'RFC 5280 asks it of those who sign, not of those who check.': [
    'rfc5280::aki::leaf-missing-aki',
    'rfc5280::aki::intermediate-missing-aki',
    'rfc5280::aki::cross-signed-root-missing-aki',
    'rfc5280::nc::permitted-dns-match-noncritical',
    'rfc5280::nc::not-allowed-in-ee-noncritical',
    'rfc5280::nc::not-allowed-in-ee-critical',
    'rfc5280::san::noncritical-with-empty-subject',
    'rfc5280::serial::too-long',
    'rfc5280::serial::zero',
    'rfc5280::ski::root-missing-ski',
    'rfc5280::ski::intermediate-missing-ski',
    'rfc5280::ca-empty-subject',
    'rfc5280::root-non-critical-basic-constraints',
    'rfc5280::leaf-ku-keycertsign',
  ],
  'Nothing asks whether a certificate was revoked.': [
    'rfc5280::crl::revoked-certificate-with-crl',
    'rfc5280::crl::crlnumber-missing',
    'rfc5280::crl::crlnumber-critical',
    'rfc5280::crl::issuer-missing-crlsign',
    'rfc5280::crl::crl-invalid-signature',
    'rfc5280::crl::crl-wrong-signing-key',
    'rfc5280::crl::crl-unknown-critical-extension',
    'rfc5280::crl::entry-unknown-critical-extension',
    'rfc5280::crl::entry-unknown-noncritical-extension',
    'rfc5280::crl::this-update-in-future',
    'rfc5280::crl::next-update-in-past',
    'rfc5280::crl::revocation-date-in-future',
    'rfc5280::crl::revocation-date-before-not-before',
    'rfc5280::crl::crl-validity-no-overlap',
    'webpki::crl::crl-duplicate-revoked-serial',
  ],
  'A server has a name, which this one does not say.': [
    'rfc5280::nc::permitted-dn-match',
  ],
  'Many hosts have an underscore.': ['rfc5280::san::underscore-dns'],
  'ML-DSA is not known.': [
    'rfc9881::ml-dsa-44',
    'rfc9881::ml-dsa-65',
    'rfc9881::ml-dsa-87',
  ],
  'Only the CA/Browser Forum asks it of those who sign.': [
    'webpki::aki::root-with-aki-missing-keyidentifier',
    'webpki::aki::root-with-aki-authoritycertissuer',
    'webpki::aki::root-with-aki-authoritycertserialnumber',
    'webpki::aki::root-with-aki-all-fields',
    'webpki::aki::root-with-aki-ski-mismatch',
    'webpki::cn::ipv4-hex-mismatch',
    'webpki::cn::ipv4-leading-zeros-mismatch',
    'webpki::cn::ipv6-uppercase-mismatch',
    'webpki::cn::ipv6-uncompressed-mismatch',
    'webpki::cn::ipv6-non-rfc5952-mismatch',
    'webpki::cn::punycode-not-in-san',
    'webpki::cn::utf8-vs-punycode-mismatch',
    'webpki::cn::not-in-san',
    'webpki::cn::case-mismatch',
    'webpki::eku::ee-anyeku',
    'webpki::eku::ee-critical-eku',
    'webpki::eku::ee-without-eku',
    'webpki::eku::root-has-eku',
    'webpki::san::public-suffix-wildcard-san',
    'webpki::san::public-suffix-multi-label-wildcard-san',
    'webpki::san::san-critical-with-nonempty-subject',
    'webpki::forbidden-rsa-not-divisible-by-8-in-root',
    'webpki::forbidden-rsa-key-not-divisible-by-8-in-leaf',
    'webpki::ee-basicconstraints-ca',
  ],
  'An extension that is not known and not critical is not read.': [
    'webpki::malformed-aia',
  ],
};

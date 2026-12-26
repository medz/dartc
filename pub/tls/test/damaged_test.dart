/// Certificates come from anybody. What is no certificate is refused, never by
/// another error, and what somebody changed is not trusted.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/certificate.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/trust.dart';

import 'support/vectors.dart';

final _now = DateTime.utc(2027).microsecondsSinceEpoch;

/// The chains of x509-limbo by name.
final _vectors = {for (final vector in limbo()) vector['id'] as String: vector};

void main() {
  test('with any byte replaced', _replaceBytes);
  test('with parts lost, repeated or moved', _moveParts);
  test(
    'by which a signature is not that of the signer any more',
    _breakSignature,
  );
}

void _replaceBytes() {
  final vector = _vectors['rfc5280::nc::permitted-dn-match']!;
  final bytes = certificatesOf(vector['trusted_certs']).single;
  for (var i = 0; i < bytes.length; i++) {
    final old = bytes[i];
    for (var value = 0; value < 256; value++) {
      bytes[i] = value;
      _read(bytes);
    }
    bytes[i] = old;
  }
}

void _moveParts() {
  final random = Random(1);
  final sources = [
    for (final MapEntry(key: id, value: vector) in _vectors.entries)
      if (!id.startsWith('bettertls::') && !id.startsWith('pathological::'))
        ...certificatesOf([vector['peer_certificate']]),
  ];
  for (var i = 0; i < 100000; i++) {
    final source = sources[random.nextInt(sources.length)];
    final other = sources[random.nextInt(sources.length)];
    final at = random.nextInt(source.length);
    final from = random.nextInt(other.length);
    final length = random.nextInt(min(20, other.length - from) + 1);
    final lost = random.nextInt(min(20, source.length - at) + 1);
    _read(
      Uint8List.fromList([
        ...source.take(at),
        ...other.skip(from).take(length),
        ...source.skip(at + lost),
      ]),
    );
  }
}

void _breakSignature() {
  final vector = _vectors['rfc5280::nc::permitted-dns-match']!;
  final [root] = certificatesOf(vector['trusted_certs']);
  final [leaf] = certificatesOf([vector['peer_certificate']]);
  bool isTrusted() {
    final certificate = _read(leaf);
    if (certificate == null) return false;
    const host = 'example.com';
    final roots = [Certificate(root)];
    return judgeServer(certificate, [], roots, host: host, now: _now) == null;
  }

  expect(isTrusted(), isTrue);
  for (var i = 0; i < leaf.length; i++) {
    for (final change in [1, 0x80]) {
      leaf[i] ^= change;
      expect(isTrusted(), isFalse, reason: 'The byte $i');
      leaf[i] ^= change;
    }
  }
}

/// The certificate of [bytes], or null if they are none. Looks at all that a
/// connection would.
Certificate? _read(Uint8List bytes) {
  try {
    final certificate = Certificate(bytes);
    certificate
      ..key
      ..constraints?.allow(certificate.names);
    // Finds no path, but looks for one.
    judgeServer(
      certificate,
      [certificate],
      const [],
      host: 'example.com',
      now: _now,
    );
    return certificate;
  } on TlsFailure {
    return null;
  }
}

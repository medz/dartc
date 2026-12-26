/// Files of certificates and keys in the text of
/// [RFC 7468](https://www.rfc-editor.org/rfc/rfc7468).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'certificate.dart';
import 'der.dart';
import 'failure.dart';

/// The certificates in [file], which may have other text around them.
///
/// Throws [TlsFailure] for one that is damaged, or leaves it out if
/// [skipsDamaged].
List<Certificate> certificatesIn(Uint8List file, {bool skipsDamaged = false}) {
  const begin = '-----BEGIN CERTIFICATE-----';
  const end = '-----END CERTIFICATE-----';
  final text = latin1.decode(file), certificates = <Certificate>[];
  var at = text.indexOf(begin);
  while (at >= 0) {
    final start = at + begin.length, stop = text.indexOf(end, start);
    at = text.indexOf(begin, start);
    try {
      // Another one that begins first is no part of this one.
      if (stop < 0 || at >= 0 && at < stop) throw malformed;
      certificates.add(.new(_decode(file, start, stop)));
    } on TlsFailure {
      if (!skipsDamaged) rethrow;
    }
  }
  return certificates;
}

/// The bytes of the first private key in [file].
Uint8List keyIn(Uint8List file) {
  final text = latin1.decode(file);
  final begin = RegExp(r'-----BEGIN ((?:RSA |EC )?PRIVATE KEY)-----');
  final found = begin.firstMatch(text);
  final end = found == null
      ? -1
      : text.indexOf('-----END ${found[1]}-----', found.end);
  if (end < 0) {
    throw const TlsFailure(.internalError, 'There is no private key.');
  }
  return _decode(file, found!.end, end);
}

/// The bytes that [file] writes in base 64 from [start] to [end].
Uint8List _decode(Uint8List file, int start, int end) {
  final digits = Uint8List(end - start);
  var length = 0;
  for (var i = start; i < end; i++) {
    if (file[i] > 0x20) digits[length++] = file[i];
  }
  try {
    return base64.decode(
      latin1.decode(Uint8List.sublistView(digits, 0, length)),
    );
  } on FormatException {
    throw malformed;
  }
}

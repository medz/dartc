/// Files of certificates and keys in the text of
/// [RFC 7468](https://www.rfc-editor.org/rfc/rfc7468).
library;

import 'dart:typed_data';

import 'certificate.dart';
import 'der.dart';
import 'failure.dart';
import 'password.dart';

/// The certificates in [file], which may have other text around them.
///
/// Throws [TlsFailure] for one that is damaged, or leaves it out if
/// [skipsDamaged].
List<Certificate> certificatesIn(Uint8List file, {bool skipsDamaged = false}) {
  const begin = '-----BEGIN CERTIFICATE-----';
  const end = '-----END CERTIFICATE-----';
  final text = String.fromCharCodes(file), certificates = <Certificate>[];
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

/// The bytes of the first private key in [file], which [password] may protect.
Uint8List keyIn(Uint8List file, [String? password]) {
  final text = String.fromCharCodes(file);
  final begin = RegExp(
    '-----BEGIN ((?:RSA |EC |ENCRYPTED )?PRIVATE KEY)-----'
    // What old files of OpenSSL say about the password.
    r'(?:\s*Proc-Type: *4,ENCRYPTED\s+DEK-Info:(.*))?',
  );
  final found = begin.firstMatch(text);
  final end = found == null
      ? -1
      : text.indexOf('-----END ${found[1]}-----', found.end);
  if (end < 0) {
    throw const TlsFailure(.internalError, 'There is no private key.');
  }
  final data = _decode(file, found!.end, end), old = found[2];
  if (old == null && found[1] != 'ENCRYPTED PRIVATE KEY') return data;
  if (password == null) {
    throw const TlsFailure(.internalError, 'The key needs a password.');
  }
  final opener = Password(password);
  return old == null ? opener.openKey(data) : opener.openOld(old, data);
}

/// The bytes that [file] writes in base 64 from [start] to [end], between which
/// blanks and ends of lines do not count.
Uint8List _decode(Uint8List file, int start, int end) {
  final bytes = Uint8List(3 * (end - start) >> 2);
  // The bits that no byte has yet, and how many.
  var held = 0, bits = 0;
  var length = 0, digits = 0, padding = 0;
  for (var i = start; i < end; i++) {
    final unit = file[i];
    if (unit <= 0x20) continue;
    digits++;
    if (unit == 0x3d) {
      padding++;
      continue;
    }
    if (padding > 0) throw malformed;
    held = held << 6 | _valueOf(unit);
    bits += 6;
    if (bits < 8) continue;
    bits -= 8;
    bytes[length++] = held >> bits;
    held &= (1 << bits) - 1;
  }
  if (digits % 4 != 0 || padding > 2 || held != 0) throw malformed;
  return Uint8List.sublistView(bytes, 0, length);
}

/// The six bits that the character [unit] stands for.
int _valueOf(int unit) => switch (unit) {
  >= 0x41 && <= 0x5a => unit - 0x41,
  >= 0x61 && <= 0x7a => unit - 0x47,
  >= 0x30 && <= 0x39 => unit + 4,
  0x2b => 62,
  0x2f => 63,
  _ => throw malformed,
};

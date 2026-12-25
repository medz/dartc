/// Numbers that are no secret, which signatures are checked with. The time that
/// a [BigInt] takes tells what it is.
library;

import 'dart:typed_data';

/// The number that [bytes] give from the highest.
BigInt numberOf(Uint8List bytes) {
  var number = BigInt.zero;
  final data = ByteData.sublistView(bytes), first = bytes.length % 4;
  for (var i = 0; i < first; i++) {
    number = (number << 8) + BigInt.from(bytes[i]);
  }
  for (var i = first; i < bytes.length; i += 4) {
    number = (number << 32) + BigInt.from(data.getUint32(i));
  }
  return number;
}

/// The [length] bytes of [number] from the highest.
Uint8List bytesOf(BigInt number, int length) {
  final bytes = Uint8List(length), data = ByteData.sublistView(bytes);
  var left = length;
  while (left >= 4) {
    data.setUint32(left -= 4, number.toUnsigned(32).toInt());
    number >>= 32;
  }
  while (left > 0) {
    bytes[--left] = number.toUnsigned(8).toInt();
    number >>= 8;
  }
  return bytes;
}

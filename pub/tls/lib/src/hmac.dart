/// Codes that need a key, and the keys that are derived with them.
library;

import 'dart:typed_data';

import 'hash.dart';
import 'wipe.dart';

/// HMAC with one key.
/// [RFC 2104](https://www.rfc-editor.org/rfc/rfc2104)
final class Hmac._(
  /// The hashes after the block that each of them starts with.
  final Hash _inner,
  final Hash _outer,
) {
  /// Uses the hash function [hash] with [key].
  factory(Hash Function() hash, Uint8List key) {
    final inner = hash(), outer = hash();
    final block = inner.blockBytes;
    final digest = key.length > block ? (hash()..add(key)).close() : null;
    // No block is longer.
    final all = Uint8List(128)..setAll(0, digest ?? key);
    final pad = Uint8List.sublistView(all, 0, block);
    for (var i = 0; i < 128; i++) {
      all[i] ^= 0x36;
    }
    inner.add(pad);
    for (var i = 0; i < 128; i++) {
      all[i] ^= 0x36 ^ 0x5c;
    }
    outer.add(pad);
    wipe(all);
    if (digest != null) wipe(digest);
    return Hmac._(inner, outer);
  }

  /// The code of [parts], one after the other.
  Uint8List of(List<Uint8List> parts) {
    final inner = _inner.copy();
    parts.forEach(inner.add);
    // With a key that others know, as the salt of [hkdfExtract] can be, this
    // digest gives the code away.
    final digest = inner.close();
    final code = (_outer.copy()..add(digest)).close();
    digest.fillRange(0, digest.length, 0);
    return code;
  }

  /// Overwrites what tells of the key, after which there is no other code.
  void clear() {
    _inner.clear();
    _outer.clear();
  }
}

/// Whether the codes [a] and [b] are the same. Where they differ does not show.
bool isSameCode(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  var different = 0;
  for (var i = 0; i < a.length; i++) {
    different |= a[i] ^ b[i];
  }
  return different == 0;
}

/// A key made of [secret], whose bits may be uneven, and [salt].
/// [RFC 5869, 2.2](https://www.rfc-editor.org/rfc/rfc5869#section-2.2)
Uint8List hkdfExtract(Hash Function() hash, Uint8List salt, Uint8List secret) {
  final hmac = Hmac(hash, salt);
  final key = hmac.of([secret]);
  hmac.clear();
  return key;
}

/// The first [length] bytes that follow from [key] for the use that [info]
/// names. Throws a [RangeError] beyond the 255
/// digests that there are.
/// [RFC 5869, 2.3](https://www.rfc-editor.org/rfc/rfc5869#section-2.3)
Uint8List hkdfExpand(
  Hash Function() hash,
  Uint8List key,
  Uint8List info,
  int length,
) {
  RangeError.checkValueInInterval(length, 0, 255 * hash().digestBytes);
  final hmac = Hmac(hash, key), result = Uint8List(length);
  final count = Uint8List(1);
  var last = Uint8List(0);
  for (var at = 0; at < length; at += last.length) {
    count[0]++;
    final next = hmac.of([last, info, count]);
    last.fillRange(0, last.length, 0);
    last = next;
    final rest = length - at;
    result.setRange(at, at + (rest < last.length ? rest : last.length), last);
  }
  last.fillRange(0, last.length, 0);
  hmac.clear();
  return result;
}

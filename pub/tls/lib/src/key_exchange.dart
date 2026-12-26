/// How two sides come to share a secret.
library;

import 'dart:math';
import 'dart:typed_data';

import 'curve.dart';
import 'x25519.dart';

/// Where the keys of an exchange come from, by the number of its group. The
/// first is what a client likes most.
enum Group(final int code) {
  x25519(29),
  p256(23),
  p384(24);

  /// The group with that number, or null if it is not known.
  static Group? of(int code) =>
      values.where((group) => group.code == code).firstOrNull;

  Curve? get curve => switch (this) {
    .x25519 => null,
    .p256 => .p256,
    .p384 => .p384,
  };
}

/// [count] random bytes.
Uint8List randomBytes(Random random, int count) {
  final bytes = Uint8List(count), words = ByteData.sublistView(bytes);
  assert(count % 4 == 0);
  for (var i = 0; i < count; i += 4) {
    words.setUint32(i, random.nextInt(1 << 32));
  }
  return bytes;
}

/// The part of a side in one exchange: a private key that nothing else uses,
/// and what the other side needs of it.
final class KeyShare._(
  final Group group,
  final Uint8List _key,

  /// What the other side gets.
  final Uint8List public,
) {
  factory(Group group, Random random) {
    final curve = group.curve;
    if (curve == null) {
      final key = randomBytes(random, 32);
      return KeyShare._(group, key, x25519PublicKey(key));
    }
    while (true) {
      final key = randomBytes(random, curve.bytes);
      final public = curve.publicKey(key);
      if (public != null) return KeyShare._(group, key, public);
    }
  }

  /// The secret that follows from [answer] of the other side, or null if that is
  /// none.
  Uint8List? secret(Uint8List answer) =>
      group.curve?.secret(_key, answer) ??
      (group == .x25519 ? x25519Secret(_key, answer) : null);

  /// Overwrites the private key.
  void clear() => _key.fillRange(0, _key.length, 0);
}

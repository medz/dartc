/// How two sides come to share a secret.
library;

import 'dart:math';
import 'dart:typed_data';

import 'compact.dart';
import 'curve.dart';
import 'ml_kem.dart';
import 'x25519.dart';

/// Where the keys of an exchange come from, by the number of its group. The
/// first is what a client likes most.
enum Group(final int code) {
  /// X25519 together with ML-KEM-768, which a quantum computer does not break.
  /// Only TLS 1.3 has it.
  /// [RFC 10024](https://www.rfc-editor.org/rfc/rfc10024)
  hybrid(0x11ec),
  x25519(29),
  p256(23),
  p384(24);

  /// The group with that number, or null if it is not known.
  static Group? of(int code) =>
      known.where((group) => group.code == code).firstOrNull;

  /// Those that this program has.
  static List<Group> get known => isCompact ? old : values;

  /// Those that TLS 1.2 has too.
  static List<Group> get old => values.sublist(1);

  Curve? get curve => switch (this) {
    .p256 => .p256,
    .p384 => .p384,
    _ => null,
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
  final Uint8List public, [

  /// The key of ML-KEM, if the [group] has one.
  final MlKemKey? _lock,
]) {
  factory(Group group, Random random) {
    final curve = group.curve;
    if (curve == null) {
      final key = randomBytes(random, 32), public = x25519PublicKey(key);
      if (group == .x25519) return KeyShare._(group, key, public);
      if (isCompact) throw StateError('This program is built without ML-KEM.');
      final seed = randomBytes(random, 64), lock = MlKemKey(seed);
      seed.fillRange(0, 64, 0);
      return KeyShare._(group, key, _join(lock.public, public), lock);
    }
    while (true) {
      final key = randomBytes(random, curve.bytes);
      final public = curve.publicKey(key);
      if (public != null) return KeyShare._(group, key, public);
    }
  }

  static Uint8List _join(Uint8List first, Uint8List second) =>
      Uint8List(first.length + second.length)
        ..setAll(0, first)
        ..setAll(first.length, second);

  /// As [_join], for secrets, which this overwrites.
  static Uint8List _joinSecrets(Uint8List first, Uint8List second) {
    final both = _join(first, second);
    first.fillRange(0, first.length, 0);
    second.fillRange(0, second.length, 0);
    return both;
  }

  /// The parts of [bytes], of which the first has [length] bytes and the second
  /// is of X25519. Null if they are of another length.
  static (Uint8List, Uint8List)? _split(Uint8List bytes, int length) =>
      bytes.length != length + 32
      ? null
      : (
          Uint8List.sublistView(bytes, 0, length),
          Uint8List.sublistView(bytes, length),
        );

  /// The key of X25519 that is part of this one, for others who know no more.
  KeyShare get plain =>
      KeyShare._(.x25519, _key, Uint8List.sublistView(public, publicKeyBytes));

  /// The secret that follows from [answer] of the other side, or null if that is
  /// none.
  Uint8List? secret(Uint8List answer) {
    if (group.curve case final curve?) return curve.secret(_key, answer);
    final lock = _lock;
    if (isCompact || lock == null) return x25519Secret(_key, answer);
    final parts = _split(answer, sealedBytes);
    if (parts == null) return null;
    final second = x25519Secret(_key, parts.$2);
    return second == null ? null : _joinSecrets(lock.open(parts.$1), second);
  }

  /// What the other side gets for its key [asked] of [group], and the secret
  /// that follows. Null if that is no key.
  static (Uint8List public, Uint8List secret)? answer(
    Group group,
    Uint8List asked,
    Random random,
  ) {
    if (!isCompact && group == .hybrid) {
      final parts = _split(asked, publicKeyBytes);
      if (parts == null) return null;
      // This tells the secret.
      final hidden = randomBytes(random, 32);
      final first = sealFor(parts.$1, hidden);
      hidden.fillRange(0, 32, 0);
      final second = answer(.x25519, parts.$2, random);
      if (first == null || second == null) return null;
      return (_join(first.$2, second.$1), _joinSecrets(first.$1, second.$2));
    }
    final share = KeyShare(group, random), secret = share.secret(asked);
    share.clear();
    return secret == null ? null : (share.public, secret);
  }

  /// Overwrites the private key.
  void clear() {
    _key.fillRange(0, _key.length, 0);
    if (!isCompact) _lock?.clear();
  }
}

/// ML-KEM-768 of [FIPS 203](https://doi.org/10.6028/NIST.FIPS.203): one side
/// makes a secret that only the other can take out of what it gets, also if that
/// has a quantum computer in between.
library;

import 'dart:typed_data';

import 'keccak.dart';

/// The bytes of what the sides send each other, and of a secret.
const publicKeyBytes = 3 * 384 + 32, sealedBytes = 3 * 320 + 128;
const _seedBytes = 32;

/// A private key, and the public key that lets others make a secret for it.
final class MlKemKey._(
  /// The private numbers, transformed.
  final List<Uint16List> _secret,
  final _PublicKey _public,

  /// What gives a secret for what nobody made for this key.
  final Uint8List _decoy,
) {
  /// The key that follows from [seed], 64 random bytes.
  factory(Uint8List seed) {
    final sponge = Sponge.sha3x512()
      ..add(Uint8List.sublistView(seed, 0, _seedBytes))
      ..add(Uint8List.fromList(const [3]));
    final both = sponge.read(2 * _seedBytes);
    sponge.clear();
    final key = MlKemKey.of(
      both.sublist(0, _seedBytes),
      Uint8List.sublistView(both, _seedBytes),
      seed.sublist(_seedBytes),
    );
    both.fillRange(0, both.length, 0);
    return key;
  }

  /// The key whose matrix follows from the public [origin], and whose private
  /// numbers follow from [seed].
  factory of(Uint8List origin, Uint8List seed, Uint8List decoy) {
    final matrix = _Matrix(origin);
    final secret = [for (var i = 0; i < 3; i++) _noise(seed, i)];
    final numbers = [
      for (var i = 0; i < 3; i++)
        _sum(matrix.times(i, secret), _noise(seed, 3 + i)),
    ];
    final bytes = Uint8List(publicKeyBytes)..setAll(3 * 384, origin);
    for (var i = 0; i < 3; i++) {
      _pack(numbers[i], 12, bytes, 384 * i);
    }
    return MlKemKey._(secret, _PublicKey(bytes, numbers, matrix), decoy);
  }

  /// Small numbers from [seed], transformed.
  static Uint16List _noise(Uint8List seed, int number) =>
      _transform(_small(seed, number));

  Uint8List get public => _public.bytes;

  /// The secret in [sealed], which has [sealedBytes]. What nobody made for this
  /// key gives another one, and nothing tells that.
  Uint8List open(Uint8List sealed) {
    final parts = [
      for (var i = 0; i < 3; i++)
        _transform(_expand(_unpack(sealed, 320 * i, 10), 10)),
    ];
    final hidden = _expand(_unpack(sealed, 3 * 320, 4), 4);
    final noise = _restore(_product(_secret, parts));
    for (var i = 0; i < 256; i++) {
      hidden[i] = _rest(hidden[i] + _prime - noise[i]);
    }
    final message = Uint8List(_seedBytes);
    _pack(_shorten(hidden, 1), 1, message, 0);
    final (secret, again) = _public.seal(message);
    final sponge = Sponge.shake256()
      ..add(_decoy)
      ..add(sealed);
    final other = sponge.read(_seedBytes);
    sponge.clear();
    var difference = 0;
    for (var i = 0; i < sealedBytes; i++) {
      difference |= sealed[i] ^ again[i];
    }
    // All ones if something differs.
    final mask = -difference >> 63;
    for (var i = 0; i < _seedBytes; i++) {
      secret[i] ^= (secret[i] ^ other[i]) & mask;
    }
    message.fillRange(0, message.length, 0);
    hidden.fillRange(0, hidden.length, 0);
    noise.fillRange(0, noise.length, 0);
    return secret;
  }

  /// Overwrites the key.
  void clear() {
    for (final numbers in _secret) {
      numbers.fillRange(0, 256, 0);
    }
    _decoy.fillRange(0, _seedBytes, 0);
  }
}

/// The secret that follows from [random], 32 bytes that nobody else knows, and
/// what lets the owner of the [public] key find it. Null if that is none.
(Uint8List secret, Uint8List sealed)? sealFor(
  Uint8List public,
  Uint8List random,
) => _PublicKey.read(public)?.seal(random);

/// A public key, as its [bytes] say.
final class _PublicKey(
  final Uint8List bytes,
  final List<Uint16List> _numbers,
  final _Matrix _matrix,
) {
  /// Reads [bytes], or gives null if they are no key.
  static _PublicKey? read(Uint8List bytes) {
    if (bytes.length != publicKeyBytes) return null;
    final numbers = [for (var i = 0; i < 3; i++) _unpack(bytes, 384 * i, 12)];
    if (numbers.any((part) => part.any((it) => it >= _prime))) return null;
    return _PublicKey(bytes, numbers, _Matrix(bytes.sublist(3 * 384)));
  }

  late final Uint8List _digest = (Sponge.sha3x256()..add(bytes)).read(
    _seedBytes,
  );

  (Uint8List secret, Uint8List sealed) seal(Uint8List message) {
    final sponge = Sponge.sha3x512()
      ..add(message)
      ..add(_digest);
    final secret = sponge.read(_seedBytes), seed = sponge.read(_seedBytes);
    sponge.clear();
    final once = [for (var i = 0; i < 3; i++) _transform(_small(seed, i))];
    final sealed = Uint8List(sealedBytes);
    for (var i = 0; i < 3; i++) {
      final part = _restore(_matrix.turnedTimes(i, once));
      _pack(_shorten(_sum(part, _small(seed, 3 + i)), 10), 10, sealed, 320 * i);
    }
    final hidden = _sum(_restore(_product(_numbers, once)), _small(seed, 6));
    final bits = _expand(_unpack(message, 0, 1), 1);
    _pack(_shorten(_sum(hidden, bits), 4), 4, sealed, 3 * 320);
    for (final numbers in [...once, hidden, bits]) {
      numbers.fillRange(0, 256, 0);
    }
    seed.fillRange(0, _seedBytes, 0);
    return (secret, sealed);
  }
}

/// The matrix that follows from 32 public bytes. Its numbers are transformed.
final class _Matrix(Uint8List origin) {
  final _rows = [
    for (var i = 0; i < 3; i++)
      [for (var j = 0; j < 3; j++) _any(origin, j, i)],
  ];

  Uint16List times(int row, List<Uint16List> column) =>
      _product(_rows[row], column);

  /// Does as [times] with a column of this matrix instead of a row.
  Uint16List turnedTimes(int index, List<Uint16List> column) =>
      _product([for (final row in _rows) row[index]], column);

  /// Numbers of which each is as likely as any other.
  static Uint16List _any(Uint8List origin, int column, int row) {
    final sponge = Sponge.shake128()
      ..add(origin)
      ..add(Uint8List.fromList([column, row]));
    final numbers = Uint16List(256);
    for (var count = 0; count < 256;) {
      final bytes = sponge.read(168);
      for (var i = 0; i < 168; i += 3) {
        final both = bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16;
        for (final number in [both & 0xfff, both >> 12]) {
          if (number < _prime && count < 256) numbers[count++] = number;
        }
      }
    }
    return numbers;
  }
}

const _prime = 3329;

/// How often [_prime] goes into [x], which is less than 2^27. The factor is
/// 2^40 divided by the prime, rounded up.
@pragma('vm:prefer-inline')
int _times(int x) => x * 330282858 >>> 40;

/// The rest of [x], which is less than 2^27, after division by [_prime].
@pragma('vm:prefer-inline')
int _rest(int x) => x - _times(x) * _prime;

/// 256 numbers around [_prime] that are at most 2 away from it.
Uint16List _small(Uint8List seed, int number) {
  final sponge = Sponge.shake256()
    ..add(seed)
    ..add(Uint8List.fromList([number]));
  final bytes = sponge.read(128), numbers = Uint16List(256);
  sponge.clear();
  for (var i = 0; i < 128; i++) {
    // The number of bits that are set in each pair.
    final pairs = (bytes[i] & 0x55) + (bytes[i] >> 1 & 0x55);
    numbers[2 * i] = _prime + (pairs & 3) - (pairs >> 2 & 3);
    numbers[2 * i + 1] = _prime + (pairs >> 4 & 3) - (pairs >> 6);
  }
  bytes.fillRange(0, 128, 0);
  return numbers;
}

/// Adds [other] to [numbers].
Uint16List _sum(Uint16List numbers, Uint16List other) {
  for (var i = 0; i < 256; i++) {
    numbers[i] = _rest(numbers[i] + other[i]);
  }
  return numbers;
}

/// The powers of 17, a 256th root of one, in the order in which [_transform]
/// needs them: by the seven bits of the exponent from the last to the first.
final _powers = () {
  final powers = Uint16List(128)..[0] = 1;
  for (var step = 64, power = 17; step > 0; step >>= 1) {
    for (var i = 0; i < 128; i += 2 * step) {
      powers[i + step] = _rest(powers[i] * power);
    }
    power = _rest(power * power);
  }
  return powers;
}();

/// Transforms [numbers], which are less than two times [_prime], so that
/// products are quick.
Uint16List _transform(Uint16List numbers) {
  final powers = _powers;
  var next = 1;
  for (var step = 128; step > 1; step >>= 1) {
    for (var start = 0; start < 256; start += 2 * step) {
      final power = powers[next++];
      for (var i = start; i < start + step; i++) {
        // Each step adds at most the prime, so 16 bits are enough.
        final x = numbers[i], y = _rest(power * numbers[i + step]);
        numbers[i] = x + y;
        numbers[i + step] = x + _prime - y;
      }
    }
  }
  for (var i = 0; i < 256; i++) {
    numbers[i] = _rest(numbers[i]);
  }
  return numbers;
}

/// Undoes [_transform].
Uint16List _restore(Uint16List numbers) {
  final powers = _powers;
  var next = 127;
  for (var step = 2; step < 256; step <<= 1) {
    for (var start = 0; start < 256; start += 2 * step) {
      final power = powers[next--];
      for (var i = start; i < start + step; i++) {
        final x = numbers[i], y = numbers[i + step];
        numbers[i] = _rest(x + y);
        numbers[i + step] = _rest(power * (y + _prime - x));
      }
    }
  }
  for (var i = 0; i < 256; i++) {
    // Divides by 128.
    numbers[i] = _rest(numbers[i] * 3303);
  }
  return numbers;
}

/// The sum of the products of each of the three [left] with that of [right], all
/// transformed.
Uint16List _product(List<Uint16List> left, List<Uint16List> right) {
  final result = Uint16List(256), powers = _powers;
  for (var i = 0; i < 256; i += 2) {
    var low = 0, middle = 0, high = 0;
    for (var part = 0; part < 3; part++) {
      final x = left[part], y = right[part];
      low += x[i] * y[i];
      middle += x[i] * y[i + 1] + x[i + 1] * y[i];
      high += x[i + 1] * y[i + 1];
    }
    final power = powers[64 + (i >> 2)];
    result[i] = _rest(
      low + _rest(high) * (i & 2 == 0 ? power : _prime - power),
    );
    result[i + 1] = _rest(middle);
  }
  return result;
}

/// Rounds [numbers] to [bits] each.
Uint16List _shorten(Uint16List numbers, int bits) {
  for (var i = 0; i < 256; i++) {
    numbers[i] = _times((numbers[i] << bits) + (_prime >> 1)) & (1 << bits) - 1;
  }
  return numbers;
}

/// Undoes [_shorten] as well as that can be.
Uint16List _expand(Uint16List numbers, int bits) {
  for (var i = 0; i < 256; i++) {
    numbers[i] = numbers[i] * _prime + (1 << bits - 1) >> bits;
  }
  return numbers;
}

/// Writes [numbers] of [bits] each to [bytes] from [start].
void _pack(Uint16List numbers, int bits, Uint8List bytes, int start) {
  var waiting = 0, count = 0, at = start;
  for (var i = 0; i < 256; i++) {
    waiting |= numbers[i] << count;
    for (count += bits; count >= 8; count -= 8) {
      bytes[at++] = waiting;
      waiting >>= 8;
    }
  }
}

/// Reads 256 numbers of [bits] each from [bytes] at [start].
Uint16List _unpack(Uint8List bytes, int start, int bits) {
  final numbers = Uint16List(256);
  var waiting = 0, count = 0, at = start;
  for (var i = 0; i < 256; i++) {
    for (; count < bits; count += 8) {
      waiting |= bytes[at++] << count;
    }
    numbers[i] = waiting & (1 << bits) - 1;
    waiting >>= bits;
    count -= bits;
  }
  return numbers;
}

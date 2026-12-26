part of '../dartc_optimize.dart';

/// What one bit is: the exclusive or of terms, in the only way to write it. The
/// numbers at even places tell kinds of terms, in order. Each bit of the number
/// after it tells whether the bit has one term of that kind. The kind zero has
/// just the term one. Null is a bit that no such sum is known for.
typedef _Bit = Int64List?;

final _zero = Int64List(0), _one = Int64List.fromList([0, 1]);

Int64List _constantBit(int value) => value & 1 == 0 ? _zero : _one;

/// Whether [bit] is a constant.
bool _isConstant(Int64List bit) =>
    bit.isEmpty || bit.length == 2 && bit[0] == 0;

_Bit _sumOf(_Bit a, _Bit b) {
  if (a == null || b == null) return null;
  if (a.isEmpty) return b;
  if (b.isEmpty) return a;
  final sum = Int64List(a.length + b.length);
  var i = 0, j = 0, n = 0;
  while (i < a.length && j < b.length) {
    final x = a[i], y = b[j];
    var terms = 0;
    if (x <= y) {
      terms = a[i + 1];
      i += 2;
    }
    if (y <= x) {
      terms ^= b[j + 1];
      j += 2;
    }
    if (terms == 0) continue;
    sum[n] = x < y ? x : y;
    sum[n + 1] = terms;
    n += 2;
  }
  for (; i < a.length; i++) {
    sum[n++] = a[i];
  }
  for (; j < b.length; j++) {
    sum[n++] = b[j];
  }
  return n == sum.length ? sum : sum.sublist(0, n);
}

bool _equalBits(_Bit a, _Bit b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Which functions of the bits that come in have a sum. Those come in words,
/// each with a number.
sealed class _Terms() {
  /// How many more words the sums for one function can take. A long one may
  /// have so many that nothing more is known once they are used up.
  int room = 1 << 22;

  /// How many calls and branches lead to what is being computed.
  var _depth = 0;

  /// What [compute] gives, or null if too many calls and branches lead there. A
  /// function may call itself without end where the way depends on a bit.
  T? within<T>(T? Function() compute) {
    if (_depth == 16) return null;
    _depth++;
    final result = compute();
    _depth--;
    return result;
  }

  /// Bit [index] of the word [word].
  Int64List input(int word, int index);

  /// The sum for the product of two bits.
  _Bit product(_Bit a, _Bit b) {
    if (a != null && a.isEmpty || b != null && b.isEmpty) return _zero;
    if (a == null || b == null) return null;
    if (_isConstant(a)) return b;
    if (_isConstant(b)) return a;
    return _product(a, b);
  }

  _Bit _product(Int64List a, Int64List b);

  /// The sum of the products of each bit of [a] and the one of [b] that is as
  /// far below [place], and how many of these are not zero. Only the bits of [a]
  /// at [places] can be ones.
  (_Bit, int) sumAt(int place, List<_Bit> a, List<_Bit> b, List<int> places) {
    var count = 0;
    _Bit sum = _zero;
    for (final i in places) {
      if (i > place || place - i >= b.length) continue;
      final next = product(a[i], b[place - i]);
      if (next != null && next.isEmpty) continue;
      count++;
      sum = _sumOf(sum, next);
    }
    return (sum, count);
  }
}

/// Each term is a function of one byte that is zero where the byte is, so a sum
/// of functions of several bytes has one term for each of them. Bits 0 to 63 of
/// a term of kind `4 · byte + i + 1` are its values for the bytes from 64 · `i`.
final class _ByteTerms() extends _Terms {
  static int byteOf(int kind) => kind - 1 >> 2;

  /// The byte that all of [bit] but its constant depends on.
  static int? onlyByte(Int64List bit) {
    final byte = byteOf(bit[bit.length - 2]);
    return byteOf(bit[bit[0] == 0 ? 2 : 0]) == byte ? byte : null;
  }

  @override
  Int64List input(int word, int index) {
    final kind = 4 * (8 * word + (index >> 3)) + 1;
    return switch (index & 7) {
      6 => .fromList([kind + 1, -1, kind + 3, -1]),
      7 => .fromList([kind + 2, -1, kind + 3, -1]),
      final i => .fromList([
        for (var j = 0; j < 4; j++) ...[kind + j, _columns[i]],
      ]),
    };
  }

  /// The values of the low six bits of a number for the numbers up to 63.
  static const _columns = [
    -0x5555555555555556,
    -0x3333333333333334,
    -0x0f0f0f0f0f0f0f10,
    -0x00ff00ff00ff0100,
    -0x0000ffff00010000,
    -0x0000000100000000,
  ];

  @override
  _Bit _product(Int64List a, Int64List b) {
    final byte = onlyByte(a);
    if (byte == null || byte != onlyByte(b)) return null;
    final x = valuesOf(a, byte), y = valuesOf(b, byte);
    return functionOf(byte, [for (var i = 0; i < 4; i++) x[i] & y[i]]);
  }

  /// The values of the function of [byte] in [bit], with its constant.
  static List<int> valuesOf(Int64List bit, int byte) {
    final all = bit.isNotEmpty && bit[0] == 0 ? -1 : 0;
    final values = [all, all, all, all];
    for (var i = 0; i < bit.length; i += 2) {
      if (bit[i] != 0 && byteOf(bit[i]) == byte) {
        values[bit[i] - 1 & 3] ^= bit[i + 1];
      }
    }
    return values;
  }

  /// The function of [byte] with these [values].
  static Int64List functionOf(int byte, List<int> values) {
    final all = -(values[0] & 1),
        terms = <int>[
          if (all != 0) ...[0, 1],
        ];
    for (var i = 0; i < 4; i++) {
      if (values[i] != all) {
        terms
          ..add(4 * byte + i + 1)
          ..add(values[i] ^ all);
      }
    }
    return .fromList(terms);
  }
}

/// Each term is an input or the product of two from different words. Kind
/// `word + 1` has the inputs of a word. The kind of a product tells both words
/// and the sum of both places, and a term the place in the first word.
final class _ProductTerms() extends _Terms {
  static const _words = 1 << 20;

  static bool isProduct(int kind) => kind >= _words << 8;

  static ({int left, int right, int places}) partsOf(int kind) => (
    left: (kind >> 28) - 1,
    right: (kind >> 8 & _words - 1) - 1,
    places: kind & 0xff,
  );

  @override
  Int64List input(int word, int index) => .fromList([word + 1, 1 << index]);

  @override
  _Bit _product(Int64List a, Int64List b) {
    final sums = <int, int>{};
    return _addTo(sums, a, b) ? _bitOf(sums) : null;
  }

  // Nearly all products of whole words have the same few kinds at one place.
  @override
  (_Bit, int) sumAt(int place, List<_Bit> a, List<_Bit> b, List<int> places) {
    var count = 0, isKnown = true;
    final sums = <int, int>{};
    for (final i in places) {
      if (i > place || place - i >= b.length) continue;
      final x = a[i], y = b[place - i];
      if (y != null && y.isEmpty) continue;
      count++;
      isKnown = isKnown && x != null && y != null && _addTo(sums, x, y);
    }
    return (isKnown ? _bitOf(sums) : null, count);
  }

  static _Bit _bitOf(Map<int, int> sums) {
    final kinds = [
      for (final MapEntry(:key, :value) in sums.entries)
        if (value != 0) key,
    ]..sort();
    return .fromList([
      for (final kind in kinds) ...[kind, sums[kind]!],
    ]);
  }

  /// Adds the product of [a] and [b], by kind, to [sums], if there is one.
  static bool _addTo(Map<int, int> sums, Int64List a, Int64List b) {
    void add(int kind, int term) => sums[kind] = (sums[kind] ?? 0) ^ term;
    for (var i = 0; i < a.length; i += 2) {
      for (var j = 0; j < b.length; j += 2) {
        final x = a[i], y = b[j];
        if (x == 0) {
          add(y, b[j + 1]);
        } else if (y == 0) {
          add(x, a[i + 1]);
        } else if (x == y || isProduct(x) || isProduct(y)) {
          return false;
        } else {
          _multiply(x, a[i + 1], y, b[j + 1], add);
        }
      }
    }
    return true;
  }

  /// Adds the products of the inputs [xs] of kind [x] and [ys] of kind [y].
  static void _multiply(
    int x,
    int xs,
    int y,
    int ys,
    void Function(int kind, int term) add,
  ) {
    final words = x < y ? x << 28 | y << 8 : y << 28 | x << 8;
    for (var left = xs; left != 0; left &= left - 1) {
      final i = _lowest(left);
      for (var right = ys; right != 0; right &= right - 1) {
        final j = _lowest(right);
        add(words | i + j, 1 << (x < y ? i : j));
      }
    }
  }

  /// The place of the lowest one in [bits].
  static int _lowest(int bits) => ((bits & -bits) - 1).bitLength;
}

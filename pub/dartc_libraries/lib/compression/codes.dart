part of 'compression.dart';

/// Room for [length] numbers of 32 bits without a sign.
Bytes _numbers(int length) => Bytes(length * 4);

extension on Bytes {
  int operator [](int index) => getUint32(index * 4);
  void operator []=(int index, int value) => set32(index * 4, value);
}

/// Symbols with how often they occur, and Huffman codes for them.
final class _Codes(final int _size) {
  static const _most = 15;

  /// How often each symbol occurs.
  final counts = _numbers(_size);

  /// For each symbol its code as the output needs it, with the length from bit
  /// 16 on.
  final codes = _numbers(_size);

  int length(int symbol) => codes[symbol] >> 16;

  void reset() => counts.fill(0, counts.length, 0);

  /// The bits that all symbols take with the codes of [other].
  int bitsWith(_Codes other) {
    var result = 0;
    for (var i = 0; i < _size; i++) {
      result += counts[i] * other.length(i);
    }
    return result;
  }

  /// Makes the shortest codes of at most [most] bits. At least two symbols get
  /// one, since not every decoder takes a code alone.
  void assign([int most = _most]) {
    // Sorted by count, then by symbol.
    final sorted = Storage<int>(_size);
    var used = 0;
    for (var i = 0; i < _size; i++) {
      final count = counts[i];
      if (count > 0) sorted[used++] = count << 16 | i;
    }
    for (var i = 0; used < 2; i++) {
      if (counts[i] == 0) sorted[used++] = 1 << 16 | i;
    }
    sortNaturally(sorted, used);
    final lengths = _lengthCounts(sorted, used, most);
    codes.fill(0, codes.length, 0);
    // The rarest symbols get the longest codes.
    var next = 0;
    for (var bits = most; bits > 0; bits--) {
      for (var i = 0; i < lengths[bits]; i++) {
        codes[sorted[next++] & 0xffff] = bits << 16;
      }
    }
    complete();
  }

  /// How many codes of each length there are for [n] symbols. Two queues hold the trees in the
  /// order of their counts: the symbols, and the trees made of two.
  static Bytes _lengthCounts(Storage<int> sorted, int n, int most) {
    final weights = _numbers(n - 1);
    final parents = _numbers(2 * n - 1);
    var leaf = 0;
    var tree = 0;
    for (var i = 0; i < n - 1; i++) {
      var weight = 0;
      for (var side = 0; side < 2; side++) {
        final isLeaf =
            tree == i || leaf < n && sorted[leaf] >> 16 <= weights[tree];
        if (isLeaf) {
          weight += sorted[leaf] >> 16;
          parents[leaf++] = n + i;
        } else {
          weight += weights[tree];
          parents[n + tree++] = n + i;
        }
      }
      weights[i] = weight;
    }

    final lengths = _numbers(most + 1);
    final depths = _numbers(n - 1);
    // How much of the code space the codes take, in units of the longest.
    var taken = 0;
    for (var i = 2 * n - 3; i >= 0; i--) {
      final depth = depths[parents[i] - n] + 1;
      if (i >= n) {
        depths[i - n] = depth;
      } else {
        final bits = min(depth, most);
        lengths[bits]++;
        taken += 1 << most - bits;
      }
    }
    // Codes that were cut take too much, so others get longer.
    while (taken > 1 << most) {
      var bits = most - 1;
      while (lengths[bits] == 0) {
        bits--;
      }
      lengths[bits]--;
      lengths[bits + 1]++;
      taken -= 1 << most - bits - 1;
    }
    // And what is left over then makes some of them shorter again.
    for (var bits = most; taken < 1 << most;) {
      final gain = 1 << most - bits;
      if (lengths[bits] > 0 && taken + gain <= 1 << most) {
        lengths[bits]--;
        lengths[bits - 1]++;
        taken += gain;
      } else {
        bits--;
      }
    }
    return lengths;
  }

  /// Gives each symbol the code that follows from the lengths.
  /// [RFC 1951, 3.2.2](https://www.rfc-editor.org/rfc/rfc1951#page-7)
  void complete() {
    final next = _numbers(_most + 2);
    for (var i = 0; i < _size; i++) {
      final bits = length(i);
      if (bits > 0) next[bits + 1]++;
    }
    for (var bits = 1; bits <= _most; bits++) {
      next[bits + 1] = next[bits + 1] + next[bits] << 1;
    }
    for (var i = 0; i < _size; i++) {
      final bits = length(i);
      if (bits > 0) {
        codes[i] = bits << 16 | _reversed(next[bits]++, bits);
      }
    }
  }
}

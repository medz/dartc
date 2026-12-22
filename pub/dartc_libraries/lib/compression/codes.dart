part of 'compression.dart';

/// Symbols with how often they occur, and Huffman codes for them.
final class _Codes(final int _size) {
  static const _most = 15;

  /// How often each symbol occurs.
  late final counts = Bytes(_size * 4);

  /// For each symbol its code as the output needs it, with the length from bit
  /// 16 on.
  late final codes = Bytes(_size * 4);

  int length(int symbol) => codes.getInt32(symbol * 4) >> 16;

  void reset() => counts.fill(0, counts.length, 0);

  /// The bits that all symbols take with the codes of [other].
  int bitsWith(_Codes other) {
    var result = 0;
    for (var i = 0; i < _size; i++) {
      result += counts.getInt32(i * 4) * other.length(i);
    }
    return result;
  }

  /// Makes the shortest codes of at most [most] bits. At least two symbols get
  /// one, since not every decoder takes a code alone.
  void assign([int most = _most]) {
    // Sorted by count, then by symbol.
    final sorted = <int>[];
    for (var i = 0; i < _size; i++) {
      final count = counts.getInt32(i * 4);
      if (count > 0) sorted.add(count << 16 | i);
    }
    for (var i = 0; sorted.length < 2; i++) {
      if (counts.getInt32(i * 4) == 0) sorted.add(1 << 16 | i);
    }
    sorted.sort();
    final lengths = _lengthCounts(sorted, most);
    codes.fill(0, codes.length, 0);
    // The rarest symbols get the longest codes.
    var next = 0;
    for (var bits = most; bits > 0; bits--) {
      for (var i = 0; i < lengths[bits]; i++) {
        codes.set32((sorted[next++] & 0xffff) * 4, bits << 16);
      }
    }
    complete();
  }

  /// How many codes of each length there are. Two queues hold the trees in the
  /// order of their counts: the symbols, and the trees made of two.
  static List<int> _lengthCounts(List<int> sorted, int most) {
    final n = sorted.length;
    final weights = List.filled(n - 1, 0);
    final parents = List.filled(2 * n - 1, 0);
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

    final lengths = List.filled(most + 1, 0);
    final depths = List.filled(n - 1, 0);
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
    final next = List.filled(_most + 2, 0);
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
        codes.set32(i * 4, bits << 16 | _reversed(next[bits]++, bits));
      }
    }
  }
}

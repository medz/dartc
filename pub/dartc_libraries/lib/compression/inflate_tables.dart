part of 'compression.dart';

/// Finds the symbol of a Huffman code by its first bits.
///
/// An entry has the length of the code in 4 bits, the number of bits after it
/// in 4, what it means in 2, and its value. The codes longer than [_root] bits
/// share an entry that leads to a table of their own. An entry of 0 stands for
/// no code.
final class _DecodingTable(
  final int _root,

  /// The most entries that codes of 15 bits can need.
  int size,
) {
  static const base = 0;
  static const literal = 1;
  static const end = 2;
  static const longer = 3;

  static const _mostBits = 15;

  final _entries = Bytes(size * 4);

  static int _entry(int value, int kind, int extra) =>
      value << 10 | kind << 8 | extra << 4;

  /// Bytes, the end of a block and lengths.
  static final _literals = [
    for (var i = 0; i < 256; i++) _entry(i, literal, 0),
    _entry(0, end, 0),
    for (final (i, start) in _lengthBases.indexed)
      _entry(start, base, _lengthExtras[i]),
  ];

  static final _distances = [
    for (final (i, start) in _distanceBases.indexed)
      _entry(start, base, _distanceExtras[i]),
  ];

  /// The codes for lengths of codes.
  static final _lengths = [for (var i = 0; i < 19; i++) _entry(i, literal, 0)];

  /// Fills the table for symbols with the lengths of their codes from [start]
  /// to [end] in [lengths]. A length of 0 is for a symbol that is not used.
  /// [meanings] has the entries without the lengths. False if there are more
  /// codes than bits, or fewer unless there is but one.
  bool fill(Bytes lengths, int start, int end, List<int> meanings) {
    final counts = List.filled(_mostBits + 1, 0);
    for (var i = start; i < end; i++) {
      counts[lengths.getUint8(i)]++;
    }
    counts[0] = 0;
    var longest = _mostBits;
    while (longest > 0 && counts[longest] == 0) {
      longest--;
    }
    _entries.fill(0, _entries.length, 0);
    if (longest == 0) return true;

    var left = 1;
    final nextCodes = List.filled(_mostBits + 2, 0);
    for (var bits = 1; bits <= _mostBits; bits++) {
      left = 2 * left - counts[bits];
      if (left < 0) return false;
      nextCodes[bits + 1] = (nextCodes[bits] + counts[bits]) << 1;
    }
    if (left > 0 && longest != 1) return false;

    // Symbols in the order of their codes.
    final places = List.filled(_mostBits + 2, 0);
    for (var bits = 1; bits <= _mostBits; bits++) {
      places[bits + 1] = places[bits] + counts[bits];
    }
    final sorted = List.filled(places[_mostBits + 1], 0);
    for (var i = start; i < end; i++) {
      final bits = lengths.getUint8(i);
      if (bits > 0) sorted[places[bits]++] = i - start;
    }
    _fillEntries(sorted, lengths, start, counts, nextCodes, meanings, longest);
    return true;
  }

  void _fillEntries(
    List<int> sorted,
    Bytes lengths,
    int start,
    List<int> counts,
    List<int> nextCodes,
    List<int> meanings,
    int longest,
  ) {
    var free = 1 << _root;
    var prefix = -1;
    var table = 0;
    var tableBits = 0;
    for (final symbol in sorted) {
      final bits = lengths.getUint8(start + symbol);
      final code = _reversed(nextCodes[bits]++, bits);
      // A symbol that the format reserves keeps 0, so that its use is an error.
      final entry = symbol < meanings.length ? meanings[symbol] | bits : 0;
      if (bits <= _root) {
        for (var i = code; i < 1 << _root; i += 1 << bits) {
          _entries.set32(i * 4, entry);
        }
        counts[bits]--;
        continue;
      }
      final low = code & (1 << _root) - 1;
      if (low != prefix) {
        // The table holds all codes that are left with this prefix.
        prefix = low;
        table = free;
        tableBits = bits - _root;
        var room = 1 << tableBits;
        while (tableBits + _root < longest) {
          room -= counts[tableBits + _root];
          if (room <= 0) break;
          tableBits++;
          room <<= 1;
        }
        free += 1 << tableBits;
        _entries.set32(low * 4, _entry(table, longer, tableBits) | _root);
      }
      counts[bits]--;
      final step = 1 << bits - _root;
      for (var i = code >> _root; i < 1 << tableBits; i += step) {
        _entries.set32((table + i) * 4, entry);
      }
    }
  }
}

/// The lowest [count] bits of [bits] in the other order.
int _reversed(int bits, int count) {
  var result = 0;
  for (var i = 0; i < count; i++) {
    result = result << 1 | bits >> i & 1;
  }
  return result;
}

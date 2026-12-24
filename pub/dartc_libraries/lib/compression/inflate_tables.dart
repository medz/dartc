part of 'compression.dart';

/// Finds the symbol of a Huffman code by its first bits.
///
/// The low 6 bits of an entry are how many the code and those that belong to it
/// have together, and bits 8 to 11 the length of the code alone. The upper half
/// is what the code stands for. The codes longer than [_root] bits share an
/// entry that leads to a table of their own. It has the number of bits that
/// tell the place in that table instead of a length.
final class _DecodingTable(
  final int _root,

  /// The most entries that codes of 15 bits can need.
  int size,
) {
  /// The bits of an entry that tell what it is. One without any is a length or
  /// distance, and one with [special] alone the end of the block.
  static const literal = 1 << 6;
  static const special = 1 << 7;
  static const longer = 1 << 14 | special;
  static const missing = 1 << 15 | special;

  static const _mostBits = 15;

  final _entries = _numbers(size);

  static int _entry(int value, int extra) => value << 16 | extra;

  /// Bytes, the end of a block and lengths.
  static final _literals = [
    for (var i = 0; i < 256; i++) _entry(i, 0) | literal,
    special,
    for (final (i, start) in _lengthBases.indexed)
      _entry(start, _lengthExtras[i]),
  ];

  static final _distances = [
    for (final (i, start) in _distanceBases.indexed)
      _entry(start, _distanceExtras[i]),
  ];

  /// The codes for lengths of codes.
  static final _lengths = [for (var i = 0; i < 19; i++) _entry(i, 0)];

  /// Fills the table for symbols with the lengths of their codes from [start]
  /// to [end] in [lengths]. A length of 0 is for a symbol that is not used.
  /// [meanings] has the entries without the lengths. False if there are more
  /// codes than bits, or fewer unless there is but one.
  bool fill(Bytes lengths, int start, int end, List<int> meanings) {
    final counts = _numbers(_mostBits + 1);
    for (var i = start; i < end; i++) {
      counts[lengths.getUint8(i)]++;
    }
    counts[0] = 0;
    var longest = _mostBits;
    while (longest > 0 && counts[longest] == 0) {
      longest--;
    }
    // Each byte of the word has the bit that both flags have in theirs.
    _entries.fill(0, _entries.length, special);
    if (longest == 0) return true;

    var left = 1;
    final nextCodes = _numbers(_mostBits + 2);
    for (var bits = 1; bits <= _mostBits; bits++) {
      left = 2 * left - counts[bits];
      if (left < 0) return false;
      nextCodes[bits + 1] = (nextCodes[bits] + counts[bits]) << 1;
    }
    if (left > 0 && longest != 1) return false;

    // Symbols in the order of their codes.
    final places = _numbers(_mostBits + 2);
    for (var bits = 1; bits <= _mostBits; bits++) {
      places[bits + 1] = places[bits] + counts[bits];
    }
    final sorted = _numbers(places[_mostBits + 1]);
    for (var i = start; i < end; i++) {
      final bits = lengths.getUint8(i);
      if (bits > 0) sorted[places[bits]++] = i - start;
    }
    _fillEntries(sorted, lengths, start, counts, nextCodes, meanings, longest);
    return true;
  }

  void _fillEntries(
    Bytes sorted,
    Bytes lengths,
    int start,
    Bytes counts,
    Bytes nextCodes,
    List<int> meanings,
    int longest,
  ) {
    var free = 1 << _root;
    var prefix = -1;
    var table = 0;
    var tableBits = 0;
    for (var place = 0; place < sorted.length >> 2; place++) {
      final symbol = sorted[place];
      final bits = lengths.getUint8(start + symbol);
      final code = _reversed(nextCodes[bits]++, bits);
      // It is an error to use a symbol that the format reserves.
      final entry = symbol < meanings.length
          ? meanings[symbol] + bits | bits << 8
          : missing;
      if (bits <= _root) {
        for (var i = code; i < 1 << _root; i += 1 << bits) {
          _entries[i] = entry;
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
        _entries[low] = _entry(table, _root) | tableBits << 8 | longer;
      }
      counts[bits]--;
      final step = 1 << bits - _root;
      for (var i = code >> _root; i < 1 << tableBits; i += step) {
        _entries[table + i] = entry;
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

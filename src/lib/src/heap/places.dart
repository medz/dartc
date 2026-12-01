import 'machine.dart';

/// The source frames indexed by the return addresses of compiled calls.
final class SourcePlaces {
  final int _table, _pairs, _blocks, _frames, _texts;
  const SourcePlaces._(
    this._table,
    this._pairs,
    this._blocks,
    this._frames,
    this._texts,
  );

  factory SourcePlaces(int table) {
    final calls = table + 8 + load32(table) * 4;
    final pairs = calls + load32(calls - 4) * 4;
    final blocks = pairs + 4 + load32(pairs) * 8;
    final frames = blocks + 8 + load32(blocks) * 4;
    final texts = frames + load32(frames - 4);
    return SourcePlaces._(table, pairs + 4, blocks + 4, frames, texts);
  }

  /// The one-based number of the frame that returns to [offset], or zero.
  int find(int offset) {
    final pages = load32(_table), page = offset >> 12, starts = _table + 4;
    if (offset < 0 || page >= pages) return 0;
    final index = starts + pages * 4 + 4, wanted = offset & 0xfff;
    var low = load32(starts + page * 4), high = load32(starts + page * 4 + 4);
    while (low < high) {
      final middle = (low + high) >> 1, word = load32(index + middle * 4);
      final found = word >> 20;
      if (found == wanted) return (word & 0xfffff) + 1;
      if (found < wanted) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return 0;
  }

  /// The name pair, source line and one-based outer frame in 20 bits each.
  int frame(int number) {
    final index = number - 1;
    var at = _frames + load32(_blocks + (index >> 4) * 4);
    var pair = 0, line = 0;
    for (var i = index & ~15; ; i++) {
      final first = _integer(at), header = first >> 3;
      at += first & 7;
      line += _signed(header >> 3);
      if ((header & 4) != 0) {
        final item = _integer(at);
        pair += _signed(item >> 3);
        at += item & 7;
      }
      var back = header & 3;
      if (back == 2) {
        final item = _integer(at);
        back += item >> 3;
        at += item & 7;
      }
      if (i == index) {
        final outer = back == 0 ? 0 : number - back;
        return pair | (line << 20) | (outer << 40);
      }
    }
  }

  static int _signed(int value) => (value >> 1) ^ -(value & 1);

  /// An unsigned base-128 integer with its byte length in the low three bits.
  static int _integer(int at) {
    var value = 0;
    for (var length = 1; ; length++) {
      final byte = load8(at++);
      value |= (byte & 127) << ((length - 1) * 7);
      if (byte < 128) return (value << 3) | length;
    }
  }

  int function(int frame) => _texts + load32(_pairs + (frame & 0xfffff) * 8);
  int file(int frame) => _texts + load32(_pairs + (frame & 0xfffff) * 8 + 4);
}

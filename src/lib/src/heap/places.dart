import 'machine.dart';

/// The source frames indexed by the return addresses of compiled calls.
final class SourcePlaces {
  final int _table, _runs, _deltas, _pairs, _blocks, _frames, _texts;
  const SourcePlaces._(
    this._table,
    this._runs,
    this._deltas,
    this._pairs,
    this._blocks,
    this._frames,
    this._texts,
  );

  factory SourcePlaces(int table) {
    final runs = table + 8 + load32(table) * 4;
    final deltas = runs + (load32(runs - 4) + 1) * 8;
    final pairs = deltas + ((load32(deltas - 4) + 3) & ~3);
    final blocks = pairs + 4 + load32(pairs) * 8;
    final frames = blocks + 8 + load32(blocks) * 4;
    final texts = frames + load32(frames - 4);
    return SourcePlaces._(
      table,
      runs,
      deltas,
      pairs + 4,
      blocks + 4,
      frames,
      texts,
    );
  }

  /// The one-based number of the frame that returns to [offset], or zero.
  int find(int offset) {
    final pages = load32(_table), page = offset >> 12, starts = _table + 4;
    if (offset < 0 || page >= pages) return 0;
    final wanted = offset & 0xfff, first = load32(starts + page * 4);
    var low = first, high = load32(starts + page * 4 + 4);
    while (low < high) {
      final middle = (low + high) >> 1;
      if (load32(_runs + middle * 8) >> 20 <= wanted) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == first) return 0;
    final run = _runs + (low - 1) * 8, head = load32(run);
    var pc = head >> 20, frame = head & 0xfffff;
    var at = _deltas + load32(run + 4);
    final end = _deltas + load32(run + 12);
    while (pc < wanted && at < end) {
      final item = _integer(at), code = item >> 3;
      at += item & 7;
      pc += code >> 2;
      switch (code & 3) {
        case 0:
          frame++;
        case 2:
          frame--;
        case 3:
          final delta = _integer(at);
          at += delta & 7;
          frame += _signed(delta >> 3);
      }
    }
    return pc == wanted ? frame + 1 : 0;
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

/// Traverses the disjoint pieces of a single name from last to first.
/// Every eighth name is complete, so a lookup reads at most eight records.
final class SourceName {
  int _previousRecord = 0;
  int widthShift = 0, startByte = 0, endByte = 0, bytesAddress = 0;

  /// Starts with the suffix, recording the code-unit width and total size in bytes.
  void read(int address) {
    final tag = _back(address);
    widthShift = (tag >> 3) & 1;
    endByte = (tag >> 4) << widthShift;
    _suffix(address - (tag & 7), endByte);
  }

  /// Inherited bytes before [startByte] can span multiple preceding suffixes.
  bool previous() {
    final wanted = startByte;
    if (wanted == 0) return false;
    do {
      final address = _previousRecord, tag = _back(address);
      _suffix(address - (tag & 7), (tag >> 4) << widthShift);
    } while (startByte >= wanted);
    endByte = wanted;
    return true;
  }

  void _suffix(int address, int size) {
    final prefix = _back(address);
    startByte = (prefix >> 3) << widthShift;
    bytesAddress = _previousRecord =
        address - (prefix & 7) - (size - startByte);
  }

  static int _back(int address) {
    var value = 0;
    for (var n = 1; ; n++) {
      final byte = load8(--address);
      value |= (byte & 127) << ((n - 1) * 7);
      if (byte < 128) return (value << 3) | n;
    }
  }
}

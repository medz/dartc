part of 'compression.dart';

/// Why [_Inflater.run] stopped.
enum _Stop() {
  needsInput,
  isFull,
  isDone,
}

enum _BlockState() {
  header,
  storedLength,
  stored,
  counts,
  lengths,
  codes,
}

/// Decompresses the blocks of DEFLATE.
final class _Inflater(final _BitReader _reader) {
  /// How much result is given at once.
  static const _part = 65536;
  static const _full = _mostWindow + _part;

  /// Room after [_full], so that neither a repetition nor its copy by words
  /// needs a check.
  static const _spare = _mostMatch + 32;

  /// The last [_mostWindow] bytes that were given, and those not given yet from
  /// [_given] to [_at]. It grows up to [_full].
  var _output = Bytes(_leastRoom + _spare);
  var _room = _leastRoom;
  static const _leastRoom = 1024;
  var _given = 0;
  var _at = 0;

  /// The most that a distance can be.
  var _window = _mostWindow;

  var _state = _BlockState.header;
  var _isLast = false;

  /// What is left of a stored block.
  var _left = 0;

  // The lengths of the codes of a block, as far as they are read.
  final _lengths = Bytes(320);
  var _read = 0;
  var _literalCount = 0;
  var _distanceCount = 0;
  var _lengthCount = 0;

  static const _literalRoot = 10;
  static const _literalMask = (1 << _literalRoot) - 1;
  static const _distanceRoot = 9;
  static const _distanceMask = (1 << _distanceRoot) - 1;

  late final _ownLiterals = _DecodingTable(_literalRoot, 1400);
  late final _ownDistances = _DecodingTable(_distanceRoot, 700);
  late final _lengthCodes = _DecodingTable(7, 128);
  late _DecodingTable _literals;
  late _DecodingTable _distances;

  static final _fixedLiterals = () {
    final lengths = Bytes(288);
    for (var i = 0; i < 288; i++) {
      lengths.set8(i, _fixedLength(i));
    }
    return _DecodingTable(_literalRoot, 1024)
      ..fill(lengths, 0, 288, _DecodingTable._literals);
  }();
  static final _fixedDistances = _DecodingTable(_distanceRoot, 512)
    ..fill(Bytes(32)..fill(0, 32, 5), 0, 32, _DecodingTable._distances);

  /// Starts with the last bytes of [dictionary] as if they had been given.
  void start(int windowBits, Bytes? dictionary) {
    _window = 1 << windowBits;
    _state = .header;
    _isLast = false;
    _given = _at = 0;
    if (dictionary == null) return;
    final length = min(dictionary.length, _mostWindow);
    _widen(length);
    _output.copy(0, dictionary, dictionary.length - length, length);
    _given = _at = length;
  }

  /// Makes room for more than [length] bytes.
  void _widen(int length) {
    while (_room <= length) {
      _room = min(_full, 4 * _room);
    }
    _output = Bytes(_room + _spare)..copy(0, _output, 0, _at);
  }

  /// What was decompressed since the last call.
  Bytes take() {
    final count = _at - _given;
    final result = Bytes.unset(count)..copy(0, _output, _given, count);
    _given = _at;
    if (_at >= _full) {
      _output.copy(0, _output, _at - _mostWindow, _mostWindow);
      _given = _at = _mostWindow;
    }
    return result;
  }

  /// Decompresses until the input or the room ends, or the last block.
  _Stop run() {
    while (true) {
      if (_at >= _room) {
        if (_at >= _full) return .isFull;
        _widen(_at);
      }
      final isReady = switch (_state) {
        .header => _readHeader(),
        .storedLength => _readStoredLength(),
        .stored => _copyStored(),
        .counts => _readCounts(),
        .lengths => _readLengths(),
        .codes => _decode(),
      };
      if (!isReady) {
        if (_at >= _room) continue;
        return .needsInput;
      }
      if (_state == .header && _isLast) return .isDone;
    }
  }

  bool _readHeader() {
    if (!_reader.has(3)) return false;
    _isLast = _reader.take(1) == 1;
    switch (_reader.take(2)) {
      case 0:
        _reader.align();
        _state = .storedLength;
      case 1:
        _literals = _fixedLiterals;
        _distances = _fixedDistances;
        _state = .codes;
      case 2:
        _state = .counts;
      case _:
        throw const FormatException('Unknown kind of compressed block');
    }
    return true;
  }

  bool _readStoredLength() {
    if (!_reader.has(32)) return false;
    _left = _reader.take(16);
    if (_reader.take(16) ^ 0xffff != _left) {
      throw const FormatException('Wrong length of a stored block');
    }
    _state = .stored;
    return true;
  }

  bool _copyStored() {
    final reader = _reader;
    while (_left > 0 && _at < _room && reader._count > 0) {
      _output.set8(_at++, reader.take(8));
      _left--;
    }
    final count = min(_left, min(_room - _at, reader._end - reader._next));
    _output.copy(_at, reader._input, reader._next, count);
    reader._next += count;
    _at += count;
    _left -= count;
    if (_left > 0) return false;
    _state = .header;
    return true;
  }

  bool _readCounts() {
    if (!_reader.has(14)) return false;
    _literalCount = _reader.take(5) + 257;
    _distanceCount = _reader.take(5) + 1;
    _lengthCount = _reader.take(4) + 4;
    if (_literalCount > 286 || _distanceCount > 30) {
      throw const FormatException('Too many codes in a compressed block');
    }
    _lengths.fill(0, 19, 0);
    _read = -_lengthCount;
    _state = .lengths;
    return true;
  }

  /// Reads the lengths of the codes for lengths while [_read] is negative, and
  /// then those of the codes themselves.
  bool _readLengths() {
    for (; _read < 0; _read++) {
      if (!_reader.has(3)) return false;
      _lengths.set8(_lengthOrder[_lengthCount + _read], _reader.take(3));
    }
    if (_read == 0) {
      if (!_lengthCodes.fill(_lengths, 0, 19, _DecodingTable._lengths)) {
        throw const FormatException('Wrong codes in a compressed block');
      }
    }
    final all = _literalCount + _distanceCount;
    while (_read < all) {
      // The last bits of the data may be fewer than the longest code.
      _reader.has(14);
      final entry = _lengthCodes._entries[_reader.peek(7)];
      final isMissing = entry & _DecodingTable.special != 0;
      final bits = entry & 63;
      final symbol = entry >> 16;
      final extra = switch (symbol) {
        16 => 2,
        17 => 3,
        18 => 7,
        _ => 0,
      };
      if (isMissing && _reader._count >= 7) {
        throw const FormatException('Unknown code in a compressed block');
      }
      if (isMissing || bits + extra > _reader._count) return false;
      _reader.take(bits);
      if (symbol < 16) {
        _lengths.set8(_read++, symbol);
        continue;
      }
      final repeated = _reader.take(extra) + (symbol == 18 ? 11 : 3);
      if (_read + repeated > all || symbol == 16 && _read == 0) {
        throw const FormatException('Wrong lengths in a compressed block');
      }
      final value = symbol == 16 ? _lengths.getUint8(_read - 1) : 0;
      _lengths.fill(_read, _read + repeated, value);
      _read += repeated;
    }
    _useOwnCodes();
    return true;
  }

  void _useOwnCodes() {
    final isRight =
        _lengths.getUint8(_endOfBlock) != 0 &&
        _ownLiterals.fill(
          _lengths,
          0,
          _literalCount,
          _DecodingTable._literals,
        ) &&
        _ownDistances.fill(
          _lengths,
          _literalCount,
          _literalCount + _distanceCount,
          _DecodingTable._distances,
        );
    if (!isRight) {
      throw const FormatException('Wrong codes in a compressed block');
    }
    _literals = _ownLiterals;
    _distances = _ownDistances;
    _state = .codes;
  }

  /// Decodes until the end of the block. False if the input or room ends first,
  /// with all bits of an incomplete code still there.
  bool _decode() {
    final reader = _reader;
    // A code for a byte or length can be found, unless the input ends.
    reader.has(_DecodingTable._mostBits);
    final input = reader._input;
    final end = reader._end;
    final output = _output;
    final room = _room;
    final window = _window;
    final literals = _literals._entries;
    final distances = _distances._entries;
    var next = reader._next;
    var bits = reader._bits;
    var count = reader._count;
    var at = _at;
    var isEnd = false;

    while (at < room) {
      // A length and a distance have at most 48 bits together. After a whole
      // word all 64 bits are there, whatever the count, so that enough are left
      // to find the next code before more come. The others come again.
      var entry = literals[bits & _literalMask];
      if (next + 8 <= end) {
        bits |= input.getInt64(next) << (count & 63);
        next += (63 - count) >> 3;
        count |= 56;
      } else {
        bits &= (1 << count) - 1;
        while (count < 48 && next < end) {
          bits |= input.getUint8(next++) << count;
          count += 8;
        }
        entry = literals[bits & _literalMask];
      }
      if (entry & _DecodingTable.special != 0) {
        rare();
        entry = _findLonger(literals, bits, entry, count);
        if (entry & _DecodingTable.missing == _DecodingTable.missing) break;
      }
      final rest = bits >>> (entry & 63);
      var used = entry & 63;
      if (entry & (_DecodingTable.literal | _DecodingTable.special) != 0) {
        if (used > count) break;
        bits = rest;
        count -= used;
        isEnd = entry & _DecodingTable.special != 0;
        if (isEnd) break;
        output.set8(at++, entry >> 16);
        continue;
      }
      final size = _valueOf(entry, bits);
      entry = distances[rest & _distanceMask];
      if (entry & _DecodingTable.special != 0) {
        rare();
        entry = _findLonger(distances, rest, entry, count - used);
        if (entry & _DecodingTable.special != 0) break;
      }
      used += entry & 63;
      if (used > count) break;
      final distance = _valueOf(entry, rest);
      if (distance > at || distance > window) {
        throw const FormatException('A distance goes back too far');
      }
      bits = rest >>> (entry & 63);
      count -= used;
      _repeat(output, at, distance, size);
      at += size;
    }
    reader
      .._next = next
      .._bits = bits & (1 << count) - 1
      .._count = count;
    _at = at;
    if (isEnd) _state = .header;
    return isEnd;
  }

  /// The length or distance of [entry], whose code [bits] start with. Shifts
  /// count modulo 64, which leaves the length of the code.
  static int _valueOf(int entry, int bits) =>
      (entry >> 16) + ((bits & (1 << (entry & 63)) - 1) >>> (entry >> 8 & 63));

  /// The entry that [entry] leads to if it does, for the code that [bits] start
  /// with. A code is only missing if fewer of them came than one can have.
  static int _findLonger(Bytes table, int bits, int entry, int count) {
    var found = entry;
    if (entry & _DecodingTable.longer == _DecodingTable.longer) {
      final place = bits >>> (entry & 63) & (1 << (entry >> 8 & 15)) - 1;
      found = table[(entry >> 16) + place];
    }
    if (found & _DecodingTable.missing == _DecodingTable.missing &&
        count >= _DecodingTable._mostBits) {
      throw const FormatException('Unknown code in compressed data');
    }
    return found;
  }

  /// Copies [size] bytes from [distance] back to [at]. They may overlap, and
  /// some after them change.
  static void _repeat(Bytes output, int at, int distance, int size) {
    var from = at - distance;
    var to = at;
    final end = at + size;
    if (distance >= 8) {
      // Most are short, and how short nobody can predict.
      do {
        output
          ..set64(to, output.getInt64(from))
          ..set64(to + 8, output.getInt64(from + 8))
          ..set64(to + 16, output.getInt64(from + 16))
          ..set64(to + 24, output.getInt64(from + 24));
        to += 32;
        from += 32;
      } while (to < end);
    } else if (distance == 1) {
      final word = output.getUint8(from) * 0x0101010101010101;
      do {
        output.set64(to, word);
        to += 8;
      } while (to < end);
    } else {
      do {
        output.set8(to++, output.getUint8(from++));
      } while (to < end);
    }
  }
}

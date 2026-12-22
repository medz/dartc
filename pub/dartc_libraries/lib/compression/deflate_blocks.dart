part of 'compression.dart';

/// Writes blocks of DEFLATE.
final class _BlockWriter(
  /// The most symbols in a block.
  final int _most, {
  required final bool _isFixed,
}) {
  /// Bytes and repetitions. The low 16 bits have a byte or the length less
  /// [_leastMatch], and those above the distance, or 0 for a byte.
  late final _symbols = Bytes(_most * 4);
  var _count = 0;

  final _literals = _Codes(286);
  final _distances = _Codes(30);
  late final _lengths = _Codes(19);

  static final _fixedLiterals = () {
    final codes = _Codes(288);
    for (var i = 0; i < 288; i++) {
      codes.codes.set32(i * 4, _fixedLength(i) << 16);
    }
    return codes..complete();
  }();
  static final _fixedDistances = () {
    final codes = _Codes(30);
    for (var i = 0; i < 30; i++) {
      codes.codes.set32(i * 4, 5 << 16);
    }
    return codes..complete();
  }();

  /// The symbol of each length less [_leastMatch].
  static final _lengthSymbols = () {
    final symbols = Bytes(256);
    for (final (i, base) in _lengthBases.indexed) {
      symbols.fill(base - _leastMatch, 256, i);
    }
    return symbols;
  }();

  /// The symbol of each distance less 1 below 256, and then of each 128 above.
  static final _distanceSymbols = () {
    final symbols = Bytes(512);
    for (final (i, base) in _distanceBases.indexed) {
      final from = base - 1;
      symbols.fill(from < 256 ? from : 256 + (from >> 7), 512, i);
    }
    return symbols;
  }();

  static int _distanceSymbol(int distance) {
    final from = distance - 1;
    return _distanceSymbols.getUint8(from < 256 ? from : 256 + (from >> 7));
  }

  var _output = Bytes(1 << 12);
  var _at = 0;

  /// The bits that do not fill a byte yet, and how many they are.
  var _bits = 0;
  var _bitCount = 0;

  bool get isFull => _count == _most;
  bool get isEmpty => _count == 0;

  void addByte(int byte) {
    _symbols.set32(_count++ * 4, byte);
    final counts = _literals.counts;
    counts.set32(byte * 4, counts.getInt32(byte * 4) + 1);
  }

  void addRepetition(int length, int distance) {
    final size = length - _leastMatch;
    _symbols.set32(_count++ * 4, distance << 16 | size);
    final literals = _literals.counts;
    final symbol = (_endOfBlock + 1 + _lengthSymbols.getUint8(size)) * 4;
    literals.set32(symbol, literals.getInt32(symbol) + 1);
    final distances = _distances.counts;
    final other = _distanceSymbol(distance) * 4;
    distances.set32(other, distances.getInt32(other) + 1);
  }

  /// What was written since the last call, without the last incomplete byte.
  Bytes? take() {
    if (_at == 0) return null;
    final result = Bytes(_at)..copy(0, _output, 0, _at);
    _at = 0;
    return result;
  }

  void _reserve(int count) {
    if (_at + count <= _output.length) return;
    final larger = Bytes(max(2 * _output.length, _at + count));
    _output = larger..copy(0, _output, 0, _at);
  }

  /// Writes [count] bits, at most 16.
  void write(int bits, int count) {
    _reserve(8);
    _bits |= bits << _bitCount;
    _bitCount += count;
    while (_bitCount >= 8) {
      _output.set8(_at++, _bits & 0xff);
      _bits >>= 8;
      _bitCount -= 8;
    }
  }

  void align() {
    if (_bitCount > 0) write(0, 8 - _bitCount);
  }

  void writeBytes(Bytes bytes, int start, int end) {
    _reserve(end - start);
    _output.copy(_at, bytes, start, end - start);
    _at += end - start;
  }

  /// Writes the symbols in the shortest way. They stand for the bytes from
  /// [start] to [end] of [data], or for more than are there if [start] is
  /// negative.
  void writeBlock(Bytes data, int start, int end, {required bool isLast}) {
    final literals = _literals.counts;
    literals.set32(_endOfBlock * 4, 1);
    final extraBits =
        _extraBits(_literals, _endOfBlock + 1, _lengthExtras) +
        _extraBits(_distances, 0, _distanceExtras);
    final fixedBits =
        3 +
        extraBits +
        _literals.bitsWith(_fixedLiterals) +
        _distances.bitsWith(_fixedDistances);
    var ownBits = fixedBits;
    var header = const <int>[];
    var literalCount = 0;
    var distanceCount = 0;
    if (!_isFixed) {
      _literals.assign();
      _distances.assign();
      literalCount = _used(_literals, 257);
      distanceCount = _used(_distances, 1);
      header = _describe(literalCount, distanceCount);
      ownBits =
          17 +
          extraBits +
          3 * _lengthCount +
          _lengths.bitsWith(_lengths) +
          header.fold<int>(0, (sum, item) => sum + (item >> 16)) +
          _literals.bitsWith(_literals) +
          _distances.bitsWith(_distances);
    }
    final storedBits = 35 + 8 * (end - start) + (-_bitCount - 3 & 7);
    if (start >= 0 && storedBits <= min(fixedBits, ownBits)) {
      writeStored(data, start, end, isLast: isLast);
    } else if (fixedBits <= ownBits) {
      write((isLast ? 1 : 0) | 1 << 1, 3);
      _writeSymbols(_fixedLiterals, _fixedDistances);
    } else {
      write((isLast ? 1 : 0) | 2 << 1, 3);
      write(literalCount - 257, 5);
      write(distanceCount - 1, 5);
      write(_lengthCount - 4, 4);
      for (var i = 0; i < _lengthCount; i++) {
        write(_lengths.length(_lengthOrder[i]), 3);
      }
      for (final item in header) {
        final code = _lengths.codes.getInt32((item & 0xff) * 4);
        write(code & 0xffff, code >> 16);
        if (item >> 16 > 0) write(item >> 8 & 0xff, item >> 16);
      }
      _writeSymbols(_literals, _distances);
    }
    _count = 0;
    _literals.reset();
    _distances.reset();
  }

  /// The bits that follow the codes of [codes] from [first] on.
  static int _extraBits(_Codes codes, int first, List<int> extras) {
    var result = 0;
    for (var i = first; i < codes._size; i++) {
      result += codes.counts.getInt32(i * 4) * extras[i - first];
    }
    return result;
  }

  static int _used(_Codes codes, int least) {
    var count = codes._size;
    while (count > least && codes.length(count - 1) == 0) {
      count--;
    }
    return count;
  }

  /// How many lengths of codes for lengths the block tells.
  var _lengthCount = 0;

  /// The lengths of all codes, each a symbol with its extra bits from bit 8 on
  /// and their number from bit 16 on.
  List<int> _describe(int literalCount, int distanceCount) {
    final all = [
      for (var i = 0; i < literalCount; i++) _literals.length(i),
      for (var i = 0; i < distanceCount; i++) _distances.length(i),
    ];
    final items = <int>[];
    for (var i = 0; i < all.length;) {
      final value = all[i];
      var run = 1;
      while (i + run < all.length && all[i + run] == value) {
        run++;
      }
      if (value == 0 && run >= 11) {
        run = min(run, 138);
        items.add(7 << 16 | run - 11 << 8 | 18);
      } else if (value == 0 && run >= 3) {
        items.add(3 << 16 | run - 3 << 8 | 17);
      } else if (i > 0 && all[i - 1] == value && run >= 3) {
        run = min(run, 6);
        items.add(2 << 16 | run - 3 << 8 | 16);
      } else {
        run = 1;
        items.add(value);
      }
      i += run;
    }
    _lengths.reset();
    for (final item in items) {
      final place = (item & 0xff) * 4;
      _lengths.counts.set32(place, _lengths.counts.getInt32(place) + 1);
    }
    _lengths.assign(7);
    _lengthCount = 19;
    while (_lengthCount > 4 &&
        _lengths.length(_lengthOrder[_lengthCount - 1]) == 0) {
      _lengthCount--;
    }
    return items;
  }

  /// Writes the bytes as they are. A block has at most 65535.
  void writeStored(Bytes data, int start, int end, {required bool isLast}) {
    var from = start;
    do {
      final to = min(end, from + 0xffff);
      write(isLast && to == end ? 1 : 0, 3);
      align();
      write(to - from, 16);
      write(to - from ^ 0xffff, 16);
      writeBytes(data, from, to);
      from = to;
    } while (from < end);
  }

  void _writeSymbols(_Codes literals, _Codes distances) {
    // A repetition has at most 48 bits. A word is written each time.
    _reserve(_count * 6 + 16);
    final output = _output;
    final symbols = _symbols;
    final literalCodes = literals.codes;
    final distanceCodes = distances.codes;
    final lengthSymbols = _lengthSymbols;
    var at = _at;
    var bits = _bits;
    var count = _bitCount;
    for (var i = 0; i < _count; i++) {
      final symbol = symbols.getInt32(i * 4);
      final size = symbol & 0xffff;
      final distance = symbol >>> 16;
      if (distance == 0) {
        final code = literalCodes.getInt32(size * 4);
        bits |= (code & 0xffff) << count;
        count += code >> 16;
      } else {
        final lengthSymbol = lengthSymbols.getUint8(size);
        var code = literalCodes.getInt32((_endOfBlock + 1 + lengthSymbol) * 4);
        bits |= (code & 0xffff) << count;
        count += code >> 16;
        bits |= size + _leastMatch - _lengthBases[lengthSymbol] << count;
        count += _lengthExtras[lengthSymbol];

        final distanceSymbol = _distanceSymbol(distance);
        code = distanceCodes.getInt32(distanceSymbol * 4);
        bits |= (code & 0xffff) << count;
        count += code >> 16;
        bits |= distance - _distanceBases[distanceSymbol] << count;
        count += _distanceExtras[distanceSymbol];
      }
      output.set64(at, bits);
      at += count >> 3;
      bits >>>= count & 0x38;
      count &= 7;
    }
    _at = at;
    _bits = bits;
    _bitCount = count;
    final end = literalCodes.getInt32(_endOfBlock * 4);
    write(end & 0xffff, end >> 16);
  }
}

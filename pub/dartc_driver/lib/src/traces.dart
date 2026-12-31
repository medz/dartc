part of '../dartc_driver.dart';

extension on _Codegen {
  _FunctionLabels? get _functionLabels => switch (labels) {
    (:final base, :final names) => _FunctionLabels(symbols[base], {
      for (final MapEntry(key: id, value: symbol) in symbols.entries)
        symbol: names[id] ?? '',
    }, names),
    null => null,
  };
}

/// The names of functions by symbol, and the symbol that their addresses
/// count from, or null where nothing looks an address up. The name is empty
/// where a trace leaves the function out.
final class _FunctionLabels(
  final String? base,
  final Map<String, String> names,

  /// The names of all functions, also of those that are only part of others.
  final Map<Declaration, String> _declared,
) {
  Map<String, Uint8List> data(Set<String> called, TextSection text) => {
    if (called.contains(functionNames)) functionNames: _encode(text),
  };

  /// The names in a module that starts with the symbol [start].
  Uint8List of(TextSection text, String start) =>
      _FunctionLabels(start, names, _declared)._encode(text);

  /// The functions of the program in the order of their addresses in [text].
  /// A function without a label is not Dart's, and so is what follows it. Functions with the same code have the
  /// first one's name, and neighbours with one name are told once.
  ///
  /// Words tell where the first function starts, how many bytes follow from
  /// there, how many bits a code takes, how many blocks there are, and from which
  /// code on a pair ends a name, and at which byte the lines of the calls start,
  /// or zero if there are none. Two for each block tell where its first function
  /// starts, from the first of all, and at which bit the block does.
  ///
  /// The rest is bits, from the lowest of each byte on, and has seven more bytes
  /// than it needs to be read in whole words. First come the two codes for each
  /// pair, and then the blocks. A block has up to 32 functions. For each but the
  /// first one it has how far that starts from the one before: the length of this
  /// number in four bits, and then it without its highest one. Four bits of zero
  /// end them. Then come the codes of the names, where a code from 128 on is a
  /// pair, and any other a unit of text. Each name ends in 10. It is empty if a
  /// trace leaves the function out, and 1 if that is not Dart's.
  Uint8List _encode(TextSection text) {
    final TextSection(:symbols, :lines) = text;
    final length = text.bytes.length;
    final byPlace = <int, String?>{};
    for (final MapEntry(key: symbol, value: at) in symbols.entries) {
      byPlace.putIfAbsent(at, () => names[symbol]);
    }
    final starts = <int>[], units = <int>[];
    String? last;
    for (final at in byPlace.keys.toList()..sort()) {
      final name = byPlace[at] ?? '\x01';
      if (name == last) continue;
      // Fifteen bits have to do for the way from one start to the next.
      while (starts.isNotEmpty && at - starts.last > 0x7fff) {
        _add(starts, units, starts.last + 0x7fff, last!);
      }
      _add(starts, units, at, last = name);
    }
    final first = starts.first;
    final calls = _CallLines(lines, first, _declared);
    final inlined = calls.names;
    if (inlined.isNotEmpty) _addBehind(units, inlined);
    final (codes, pairs, ends) = _paired(units);
    final width = (127 + pairs.length).bitLength;
    final blocks = (starts.length + 31) >> 5;
    final header = Int32List(6 + 2 * blocks);
    header.setAll(0, [
      first - (base == null ? 0 : symbols[base]!),
      length - first,
      width,
      blocks,
      ends,
    ]);
    final bits = _Bits();
    for (final pair in pairs) {
      bits
        ..add(pair >> 16, width)
        ..add(pair & 0xffff, width);
    }
    var next = 0;
    for (var i = 0; i < blocks; i++) {
      final at = 32 * i;
      header[6 + 2 * i] = starts[at] - first;
      header[7 + 2 * i] = 8 * header.lengthInBytes + bits.length;
      for (var j = at + 1; j < at + 32 && j < starts.length; j++) {
        final far = starts[j] - starts[j - 1], length = far.bitLength;
        bits
          ..add(length, 4)
          ..add(far - (1 << length - 1), length - 1);
      }
      bits.add(0, 4);
      while (codes[next] != 0) {
        bits.add(codes[next++], width);
      }
      next++;
    }
    final places = <String, int>{};
    final behind = 8 * header.lengthInBytes + bits.length;
    var place = 0;
    for (final name in inlined) {
      places[name] = place;
      int code;
      do {
        bits.add(code = codes[next++], width);
        place++;
      } while (code != 10 && code < ends);
    }
    final packed = bits.bytes;
    final table = calls.isEmpty ? Uint8List(0) : calls.encode(places, behind);
    if (!calls.isEmpty) header[5] = header.lengthInBytes + packed.length;
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(packed)
          ..add(table)
          ..add(Uint8List(7)))
        .takeBytes();
  }

  /// Adds a function to [starts], and its name to [text], where a zero ends each
  /// block.
  static void _add(List<int> starts, List<int> text, int at, String name) {
    if (starts.isNotEmpty && starts.length & 31 == 0) text.add(0);
    starts.add(at);
    assert(name.codeUnits.every((unit) => unit < 128));
    text
      ..addAll(name.codeUnits)
      ..add(10);
  }

  /// Adds names that stand in no block behind the blocks in [text].
  static void _addBehind(List<int> text, Iterable<String> names) {
    text.add(0);
    for (final name in names) {
      assert(name.codeUnits.every((unit) => unit < 128));
      text
        ..addAll(name.codeUnits)
        ..add(10);
    }
  }

  /// [text] with codes for the pairs that are in it more than twice, the two
  /// codes of each such pair, and from which code on they end a name. None goes
  /// on after that, so that names can be counted without a look at the pairs. A
  /// pair may have others in it. Those that come most often are replaced first,
  /// many at once.
  static (List<int>, List<int>, int) _paired(List<int> text) {
    var codes = Uint16List.fromList([...text, 0]);
    final counts = _PairCounts();
    final pairs = <int>[], endCodes = <int>[];
    final ends = Uint8List(4096)..[0] = 1;
    ends[10] = 1;
    while (pairs.length < 4096 - 128) {
      counts.clear();
      for (var i = 1; i < codes.length; i++) {
        final a = codes[i - 1], b = codes[i];
        if (b == 0 || ends[a] != 0) continue;
        counts.add(a << 16 | b);
      }
      final often = counts.most;
      if (often.isEmpty) break;
      // No place may be in two of them.
      final left = Uint8List(4096), right = Uint8List(4096);
      final chosen = <int, int>{};
      for (final counted in often.reversed) {
        if (pairs.length == 4096 - 128) break;
        final pair = counted & 0xffffffff, a = pair >> 16, b = pair & 0xffff;
        if (right[a] != 0 || left[b] != 0) continue;
        left[a] = 1;
        right[b] = 1;
        final code = chosen[pair] = 128 + pairs.length;
        if (ends[b] != 0) {
          ends[code] = 1;
          endCodes.add(code);
        }
        pairs.add(pair);
      }
      var length = 0;
      for (var i = 0; i < codes.length; i++) {
        final a = codes[i], b = i + 1 < codes.length ? codes[i + 1] : 0;
        final code = left[a] != 0 && right[b] != 0 ? chosen[a << 16 | b] : null;
        codes[length++] = code ?? a;
        if (code != null) i++;
      }
      codes = .sublistView(codes, 0, length);
    }
    final order = [
      for (var i = 0; i < 128; i++) i,
      for (var i = 128; i < 128 + pairs.length; i++)
        if (ends[i] == 0) i,
    ];
    final first = order.length;
    order.addAll(endCodes);
    final places = List.filled(order.length, 0);
    for (final (i, code) in order.indexed) {
      places[code] = i;
    }
    return (
      [for (final code in codes) places[code]],
      [
        for (final code in order.skip(128))
          if (pairs[code - 128] case final pair)
            places[pair >> 16] << 16 | places[pair & 0xffff],
      ],
      first,
    );
  }
}

/// How often each pair of codes comes. A long text has few pairs, and is looked
/// through many times.
final class _PairCounts() {
  /// The pair at each place, or zero, which is none, and its count.
  var _pairs = Int32List(1 << 9), _counts = Int32List(1 << 9);

  /// How many pairs there are, and the highest count.
  var _length = 0, _most = 0;

  void clear() {
    _pairs.fillRange(0, _pairs.length, 0);
    _counts.fillRange(0, _counts.length, 0);
    _length = _most = 0;
  }

  void add(int pair, [int count = 1]) {
    final last = _pairs.length - 1;
    var at = pair * 0x9e3779b1 >> 16 & last;
    while (_pairs[at] != pair) {
      if (_pairs[at] == 0) {
        _pairs[at] = pair;
        _length++;
        break;
      }
      at = at + 1 & last;
    }
    _most = max(_most, _counts[at] += count);
    if (2 * _length > last) _grow();
  }

  void _grow() {
    final pairs = _pairs, counts = _counts;
    _pairs = Int32List(2 * pairs.length);
    _counts = Int32List(2 * pairs.length);
    _length = 0;
    for (final (i, pair) in pairs.indexed) {
      if (pair != 0) add(pair, counts[i]);
    }
  }

  /// The pairs that come three times or more and at least three quarters as often
  /// as any, each below its count, from the rarest on.
  List<int> get most {
    final least = max(3, _most * 3 >> 2);
    return [
      for (final (i, count) in _counts.indexed)
        if (count >= least) count << 32 | _pairs[i],
    ]..sort();
  }
}

/// Bits in bytes, from the lowest of each on.
final class _Bits() {
  final _bytes = BytesBuilder(copy: false);
  var _rest = 0, _count = 0;

  int get length => 8 * _bytes.length + _count;

  /// Adds the lowest [count] bits of [value], which has no others.
  void add(int value, int count) {
    _rest |= value << _count;
    _count += count;
    for (; _count >= 8; _count -= 8) {
      _bytes.addByte(_rest & 0xff);
      _rest >>= 8;
    }
  }

  /// All of them. No more can be added.
  Uint8List get bytes => (_bytes..addByte(_rest)).takeBytes();
}

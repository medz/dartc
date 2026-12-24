part of '../dartc_driver.dart';

extension on _Codegen {
  _FunctionLabels? get _functionLabels => switch (labels) {
    (:final base, :final names) => _FunctionLabels(symbols[base], {
      for (final MapEntry(key: id, value: symbol) in symbols.entries)
        symbol: names[id] ?? '',
    }),
    null => null,
  };
}

/// The names of functions by symbol, and the symbol that their addresses
/// count from, or null where nothing looks an address up. The name is empty
/// where a trace leaves the function out.
final class _FunctionLabels(
  final String? base,
  final Map<String, String> names,
) {
  Map<String, Uint8List> data(Set<String> called, TextSection text) => {
    if (called.contains(functionNames))
      functionNames: _encode(text.symbols, text.bytes.length),
  };

  /// The names in a module that starts with the symbol [start].
  Uint8List of(TextSection text, String start) =>
      _FunctionLabels(start, names)._encode(text.symbols, text.bytes.length);

  /// The functions of the program in the order of their addresses in
  /// [symbols]. A function without a label is not Dart's, and so is what
  /// follows the text of [length] bytes. Functions with the same code have the
  /// first one's name, and neighbours with one name are told once.
  ///
  /// Words tell where the first function starts, how many bytes follow from
  /// there, how many bits the place of a name takes, and where the names and
  /// their parts are. One more for every 64 KiB of text counts the functions
  /// that start before it. Then come the low half of each start, from the
  /// first, and the places of the names, one right after the other. A place is
  /// zero if the function is not Dart's and one if a trace leaves it out. A
  /// name has a number for each of its parts, twice the place of that and one
  /// more if another part follows. These numbers and the lengths before the
  /// parts have seven bits to a byte. The last part can be read in whole words.
  Uint8List _encode(Map<String, int> symbols, int length) {
    final byPlace = <int, String?>{};
    for (final MapEntry(key: symbol, value: at) in symbols.entries) {
      byPlace.putIfAbsent(at, () => names[symbol]);
    }
    final functions = <(int, String?)>[];
    for (final at in byPlace.keys.toList()..sort()) {
      final name = byPlace[at];
      if (functions.lastOrNull case (_, final last) when last == name) continue;
      functions.add((at, name));
    }
    final (parts, partPlaces) = _partsOf(functions);
    final told = BytesBuilder(copy: false), places = <String?, int>{null: 0};
    places[''] = 1;
    for (final (_, name) in functions) {
      places.putIfAbsent(name, () {
        final place = 2 + told.length, own = name!.split('.');
        for (final (i, part) in own.indexed) {
          _number(told, 2 * partPlaces[part]! + (i + 1 < own.length ? 1 : 0));
        }
        return place;
      });
    }
    final first = functions.first.$1, count = functions.length;
    final width = (2 + told.length).bitLength;
    final regions = (length - first >> 16) + 1;
    final starts = Uint16List(count), before = Int32List(regions + 1);
    final own = Uint8List(width * count + 7 >> 3);
    for (final (i, (start, name)) in functions.indexed) {
      starts[i] = start - first;
      before[(start - first >> 16) + 1] = i + 1;
      final at = width * i, place = places[name]! << (at & 7);
      for (var byte = 0; place >> 8 * byte != 0; byte++) {
        own[(at >> 3) + byte] |= place >> 8 * byte;
      }
    }
    for (var i = 1; i <= regions; i++) {
      if (before[i] == 0) before[i] = before[i - 1];
    }
    final header = Int32List(5);
    final namesAt =
        header.lengthInBytes +
        before.lengthInBytes +
        starts.lengthInBytes +
        own.length;
    header.setAll(0, [
      first - (base == null ? 0 : symbols[base]!),
      length - first,
      width,
      namesAt,
      namesAt + told.length,
    ]);
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(before.buffer.asUint8List())
          ..add(starts.buffer.asUint8List())
          ..add(own)
          ..add(told.takeBytes())
          ..add(parts)
          ..add(Uint8List(7)))
        .takeBytes();
  }

  /// The parts of the names of [functions], those most used first, and where
  /// each is among them.
  static (Uint8List, Map<String, int>) _partsOf(
    List<(int, String?)> functions,
  ) {
    final uses = <String, int>{};
    for (final (_, name) in functions) {
      if (name == null || name.isEmpty) continue;
      for (final part in name.split('.')) {
        uses.update(part, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final text = BytesBuilder(copy: false), places = <String, int>{};
    final parts = uses.keys.toList()
      ..sort(
        (a, b) => switch (uses[b]! - uses[a]!) {
          0 => a.compareTo(b),
          final more => more,
        },
      );
    for (final part in parts) {
      places[part] = text.length;
      final bytes = utf8.encode(part);
      _number(text, bytes.length);
      text.add(bytes);
    }
    return (text.takeBytes(), places);
  }

  static void _number(BytesBuilder output, int value) {
    while (value >= 128) {
      output.addByte(128 | value & 127);
      value >>= 7;
    }
    output.addByte(value);
  }
}

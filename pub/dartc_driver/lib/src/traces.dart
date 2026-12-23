part of '../dartc_driver.dart';

extension on _Codegen {
  FunctionLabels? get _functionLabels => switch (labels) {
    (:final base, :final names) => FunctionLabels(symbols[base], {
      for (final MapEntry(key: id, value: symbol) in symbols.entries)
        symbol: names[id] ?? '',
    }),
    null => null,
  };
}

/// The names of functions by symbol, and the symbol that their addresses
/// count from, or null where nothing looks an address up. The name is empty
/// where a trace leaves the function out.
final class FunctionLabels(
  final String? base,
  final Map<String, String> names,
) {
  Map<String, Uint8List> data(Set<String> called, TextSection text) => {
    if (called.contains(functionNames))
      functionNames: _encode(text.symbols, text.bytes.length),
  };

  /// The functions of the program in the order of their addresses in
  /// [symbols]. A function without a label is not Dart's, and so is what
  /// follows the text of [length] bytes.
  Uint8List _encode(Map<String, int> symbols, int length) {
    final starts = [
      for (final MapEntry(key: symbol, value: at) in symbols.entries)
        (at, names[symbol]),
      (length, null),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final table = BytesBuilder(copy: false), text = BytesBuilder(copy: false);
    final origin = base == null ? 0 : symbols[base]!;
    final first = 4 + 8 * starts.length, places = <String, int>{};
    void word(int value) => table.add(
      Uint8List(4)..buffer.asByteData().setInt32(0, value, .little),
    );
    word(starts.length);
    for (final (at, name) in starts) {
      word(at - origin);
      word(switch (name) {
        null => 0,
        '' => 1,
        _ => places.putIfAbsent(name, () {
          final place = first + text.length, bytes = utf8.encode(name);
          text
            ..add([bytes.length & 0xff, bytes.length >> 8])
            ..add(bytes);
          return place;
        }),
      });
    }
    return (table..add(text.takeBytes())).takeBytes();
  }
}

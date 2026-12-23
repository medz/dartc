part of '../coff.dart';

const _coffSymbolBytes = 18;
const _external = 2, _static = 3, _joined = 104;

/// The symbols of an object or an image, with the names that are longer than
/// eight bytes.
final class CoffSymbols() {
  final _table = ByteWriter(.little), _names = ByteWriter(.little);

  /// How many entries the table has.
  int get length => _table.length ~/ _coffSymbolBytes;

  /// Adds a symbol of [section], or an undefined one if that is 0, and gives
  /// its number. One that [isSection] stands for the parts of that name in
  /// all objects.
  int add(
    String name, {
    required int section,
    required int value,
    bool isFunction = false,
    bool isExternal = false,
    bool isSection = false,
  }) {
    final number = length;
    final use = isSection
        ? _joined
        : isExternal
        ? _external
        : _static;
    _add(name, section, value, use, isFunction: isFunction);
    return number;
  }

  /// Adds the symbol for the start of a section of [bytes].
  int addSection(String name, int section, int bytes, int relocations) {
    final number = length;
    _add(name, section, 0, _static, more: 1);
    _table
      ..u32(bytes)
      ..u16(relocations >= _manyRelocations ? _manyRelocations : relocations)
      ..zeros(12);
    return number;
  }

  void _add(
    String name,
    int section,
    int value,
    int use, {
    bool isFunction = false,
    int more = 0,
  }) {
    const function = 0x20;
    final bytes = utf8.encode(name);
    if (bytes.length <= 8) {
      _table.text(name, 8);
    } else {
      _table
        ..u32(0)
        ..u32(4 + _names.length);
      _names
        ..bytes(bytes)
        ..u8(0);
    }
    _table
      ..u32(value)
      ..u16(section)
      ..u16(isFunction ? function : 0)
      ..u8(use)
      ..u8(more);
  }

  /// The table and the names behind it, which start with their size.
  Uint8List finish() {
    final names = _names.finish();
    return (ByteWriter(.little)
          ..bytes(_table.finish())
          ..u32(4 + names.length)
          ..bytes(names))
        .finish();
  }
}

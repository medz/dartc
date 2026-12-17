import 'dart:typed_data';

/// What the last segment has for loaders and linkers, one after the other.
final class LinkTables(
  final Uint8List fixups,
  final Uint8List exports,
  final ({Uint8List symbols, Uint8List names}) symbolTable,
  final int symbolCount, {

  /// How many symbols at the start are local, which loaders do not look at.
  final int localCount = 0,
}) {
  /// Where each is.
  int get exportsOffset => fixups.length;
  int get symbolsOffset => exportsOffset + exports.length;
  int get namesOffset => symbolsOffset + symbolTable.symbols.length;

  int get length =>
      symbolCount == 0 ? symbolsOffset : namesOffset + symbolTable.names.length;

  Iterable<Uint8List> get parts sync* {
    yield fixups;
    yield exports;
    if (symbolCount > 0) {
      yield symbolTable.symbols;
      yield symbolTable.names;
    }
  }
}

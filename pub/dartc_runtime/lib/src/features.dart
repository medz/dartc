part of '../dartc_runtime.dart';

/// The tables in the first words of each module, as offsets from its start.
enum FeatureTable() {
  frames,
  handlers,
  names,
}

/// Where a program puts the modules of its features: [count] places of [stride]
/// bytes each, a power of two, from [symbol] on.
final class const FeatureSpace(
  final String symbol, {
  required final int stride,
  required final int count,
}) {
  int get bytes => stride * count;

  /// Goes on where [address] is in a module, with the start of the module and
  /// the distance from there, and leads to [other] otherwise.
  (WordBlock, ValueId, ValueId) locate(
    WordBuilder f,
    WordBlock from,
    ValueId address,
    Edge other,
  ) {
    final inside = f.block(), space = from.add(DataAddress(symbol));
    final distance = from.add(SubI64(address, space));
    from.end = Branch(
      from.add(UnsignedLessI64(distance, from.number(bytes))),
      inside.edge(),
      other,
    );
    final at = inside.add(AndI64(distance, inside.number(stride - 1)));
    return (inside, inside.add(SubI64(address, at)), at);
  }

  ValueId table(WordBlock b, ValueId module, FeatureTable table) =>
      b.add(AddI64(module, b.add(LoadWord(module, .word32, 4 * table.index))));
}

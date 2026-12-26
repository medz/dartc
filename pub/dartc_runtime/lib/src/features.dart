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
    final inside = f.block(), space = from.data(symbol);
    final distance = from.minus(address, space);
    from.fork(from.below(distance, from.number(bytes)), inside.edge(), other);
    final at = inside.both(distance, inside.number(stride - 1));
    return (inside, inside.minus(address, at), at);
  }

  ValueId table(WordBlock b, ValueId module, FeatureTable table) =>
      b.sum(module, b.load(module, .word32, 4 * table.index));
}

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';

import 'encoding.dart' show d0;

/// Registers that a call may change. x8 and x16 to x18 are left out: x16 and
/// x17 are scratch here and x18 belongs to the platform.
const _volatile = [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15];

/// Registers that a call keeps. x28 is kept as well, by not using it.
const preservedWords = [19, 20, 21, 22, 23, 24, 25, 26, 27];

// d8 through d15 preserve their low 64 bits. Both inputs to a binary
// operation may need to be recovered from spills at once.
final _preservedDoubles = [for (var i = 8; i < 16; i++) d0 + i];
final _volatileDoubles = [
  for (var i = 0; i < 30; i++)
    if (i < 8 || i >= 16) d0 + i,
];
final _wordRegisters = [..._volatile, ...preservedWords];
final _doubleRegisters = [..._volatileDoubles, ..._preservedDoubles];

/// AAPCS64 passes integers and floating-point values independently, and
/// reserves x8 for the address of an indirect result. More results than a C
/// function has use the rest of the same registers.
const _wordArguments = [0, 1, 2, 3, 4, 5, 6, 7];
final _floatingArguments = [for (var i = 0; i < 8; i++) d0 + i];

// Reserve a third scratch lane only for bodies that may need three
// floating operands at once, all of which could have been spilled.
final ordinaryRegisters = _bank(_doubleRegisters);
final _products = _bank([
  for (final r in _doubleRegisters)
    if (r != d0 + 29) r,
]);

RegisterFile _bank(List<int> doubles) => RegisterFile(
  words: _wordRegisters,
  doubles: doubles,
  preserved: preservedWords,
  preservedDoubles: _preservedDoubles,
  bank: [...preservedWords, ..._preservedDoubles],
  wordArguments: _wordArguments,
  floatingArguments: _floatingArguments,
  resultArea: 8,
  context: 15,
  wordResults: _wordArguments,
  // LSE has the old word in x1 before x0.
  exchange: (changes: 5, kept: {2}, inPlace: false),
  floatingResults: _floatingArguments,
);

final class Allocation(
  LirFunction function, {
  Set<String> pageStarts = const {},
  super.isolated,
}) extends RegisterAllocation {
  this
    : super(
        function,
        usesProducts(function) ? _products : ordinaryRegisters,
        isolate: 28,
        direct: fitsOffset,
        floatingWords: true,
        storesMakeFrames: true,
        flagsStay: true,
      ) {
    // The linker adds a word-aligned symbol's low bits without carry.
    pageBases = directBases(
      function,
      (symbol) => pageStarts.contains(symbol) ? null : 0,
      (offset, width) =>
          fitsOffset(offset, width) &&
          offset + width.bytes <= 4096 &&
          offset + 4088 <= 4095 * width.bytes,
    ).keys.toSet()..removeAll(_pairedBases(function));
  }

  /// Addresses whose loads form at least two pairs. An LDP offset cannot
  /// hold the low bits of a symbol. One ADD then replaces two or more loads.
  static Iterable<ValueId> _pairedBases(LirFunction function) {
    final pairs = <ValueId, int>{};
    for (final block in function.blocks) {
      final defs = block.definitions;
      for (var i = 0; i + 1 < defs.length; i++) {
        if ((defs[i].$2, defs[i + 1].$2)
            case (
              LoadWord(:final address, width: .word, :final offset),
              LoadWord(address: final other, width: .word, offset: final after),
            )
            when address == other && after == offset + 8 && after <= 504) {
          pairs.update(address, (n) => n + 1, ifAbsent: () => 1);
          i++;
        }
      }
    }
    return pairs.keys.where((base) => pairs[base]! > 1);
  }

  late final Set<ValueId> pageBases;

  static bool fitsOffset(int offset, AccessWidth width) =>
      offset >= 0 && offset % width.bytes == 0 && offset < 4096 * width.bytes;
}

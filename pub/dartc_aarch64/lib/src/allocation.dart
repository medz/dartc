import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';

import 'encoding.dart' show d0;

/// Registers that a call may change. x8 and x16 to x18 are left out: x16 and
/// x17 are scratch here and x18 belongs to the platform.
const _volatile = [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15];

/// Registers that a call keeps. x28 is kept as well, by not using it.
const preservedWords = [19, 20, 21, 22, 23, 24, 25, 26, 27];

// d8 through d15 preserve their low 64 bits. d31 is scratch for spills.
final _preservedDoubles = [for (var i = 8; i < 16; i++) d0 + i];
final _volatileDoubles = [
  for (var i = 0; i < 31; i++)
    if (i < 8 || i >= 16) d0 + i,
];
final _wordRegisters = [..._volatile, ...preservedWords];
final _doubleRegisters = [..._volatileDoubles, ..._preservedDoubles];

/// AAPCS64 assigns integer and floating-point arguments independently.
Iterable<(ValueId, int)> argumentRegisters(
  List<ValueId> arguments,
  CallSignature signature,
) sync* {
  var word = 0, floating = d0;
  for (final (i, argument) in arguments.indexed) {
    // AAPCS64 reserves x8 for the caller's indirect result area.
    final register = signature.recordResult != 0 && i == arguments.length - 1
        ? 8
        : signature.doubles.contains(i)
        ? floating++
        : word++;
    yield (argument, register);
  }
}

int resultRegister(CallSignature signature) => signature.returnsDouble ? d0 : 0;

final _registers = RegisterFile(
  words: _wordRegisters,
  doubles: _doubleRegisters,
  preserved: preservedWords,
  preservedDoubles: _preservedDoubles,
  arguments: argumentRegisters,
  result: resultRegister,
);

final class Allocation(
  LirFunction function, {
  Set<String> pageStarts = const {},
  Map<String, int> isolated = const {},
}) extends RegisterAllocation {
  this : super(function, _registers, isolated: isolated, isolate: 28) {
    _pages(pageStarts);
  }

  /// Data addresses used only as the base of loads and stores whose offsets
  /// can take the address's low twelve bits, at most 4088 since data is
  /// aligned to words. They hold only the page.
  final pageBases = <ValueId>{};

  void _pages(Set<String> pageStarts) {
    // An object file's linker adds the offset to the symbol's low bits
    // without carrying, so the access stays within one page.
    bool fits(int offset, AccessWidth width) =>
        offset >= 0 &&
        offset % width.bytes == 0 &&
        offset + width.bytes <= 4096 &&
        offset + 4088 <= 4095 * width.bytes;
    final unfit = <ValueId>{};
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is DataAddress && !pageStarts.contains(op.symbol)) {
          pageBases.add(id);
        }
        final base = switch (op) {
          LoadWord(:final address, :final width, :final offset)
              when fits(offset, width) =>
            address,
          LoadReference(:final address, :final offset)
              when fits(offset, .word) =>
            address,
          StoreWord(:final address, :final value, :final width, :final offset)
              when value != address && fits(offset, width) =>
            address,
          _ => null,
        };
        unfit.addAll(operandsOf(op).where((v) => v != base));
      }
      unfit.addAll([
        ...switch (block.end) {
          Return(:final value) => [value],
          Branch(:final condition) => [condition],
          Jump() => const <ValueId>[],
        },
        for (final edge in block.end.edges) ...edge.arguments,
      ]);
    }
    pageBases.removeAll(unfit);
  }
}

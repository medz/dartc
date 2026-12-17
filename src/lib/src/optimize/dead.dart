import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/hir.dart';

/// What of the code that starts at [entry] is needed.
List<HirBlock> removeDead(HirBlock entry) {
  final blocks = entry.terminator!.edges.isEmpty
      ? [entry]
      : reversePostorder(
          entry,
          (block) => block.terminator!.edges.map((edge) => edge.target),
        );
  final needed = Set<HirValue>.identity();
  late final stores = <HirNew, List<HirInstruction>>{};
  final pending = <HirValue>[];
  void need(HirValue value) {
    if (needed.add(value)) pending.add(value);
  }

  for (final block in blocks) {
    for (final instruction in block.instructions) {
      final target = switch (instruction) {
        HirStore(:final object) || HirPacked(output: final object) => object,
        _ => null,
      };
      if (target is HirNew) {
        (stores[target] ??= []).add(instruction);
      } else if (_hasEffect(instruction)) {
        need(instruction);
      }
    }
    final end = block.terminator!;
    end.inputs.forEach(need);
    for (final edge in end.edges) {
      edge.arguments.forEach(need);
    }
  }
  while (pending.isNotEmpty) {
    final value = pending.removeLast();
    if (value is HirInstruction) value.inputs.forEach(need);
    // What objects hold matters if they do.
    if (value is HirNew) stores[value]?.forEach(need);
  }
  for (final block in blocks) {
    block.instructions.retainWhere(needed.contains);
  }
  return blocks;
}

/// Whether this instruction still matters when no code uses its result.
bool _hasEffect(HirInstruction instruction) => switch (instruction) {
  HirPacked() ||
  HirStore() ||
  HirStoreElement() ||
  HirStoreGlobal() ||
  HirMachine() => true,
  HirCall() || HirVirtualCall() => true,
  _ => false,
};

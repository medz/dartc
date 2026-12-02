import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'partition.dart';

/// Ordered block counts for one application run, before compact placement.
/// The training driver reads the counters after the request has returned.
final class BlockProfile(final Uint64List visits);

/// Adds ordinary raw loads and stores to an isolated training build. The
/// compiled application's module keeps its original functions and signatures.
LirModule countBlocks(LirModule module, {required int resultOffset}) {
  const table = '.profile.blocks', read = '.profile.read';
  var ordinal = 0;
  for (final f in module.functions) {
    for (final b in f.blocks) {
      final first = LirBlock();
      final base = first.add(SymbolAddress(table));
      final off = 8 * ordinal++;
      final count = first.add(Load(.i64, base, offset: off));
      final one = first.add(ConstInt(1));
      first.add(
        Store(.i64, base, first.add(IntBinary(.add, count, one)), offset: off),
      );
      b.instructions.insertAll(0, first.instructions);
    }
  }
  final sig = LirSignature([.ptr, .ptr]), body = LirBlock(sig.parameters);
  final data = body.add(SymbolAddress(table));
  body.add(
    Store(
      .i64,
      body.parameters.first,
      body.add(Convert(.ptrToInt, data)),
      offset: resultOffset,
    ),
  );
  body.end(Return());
  return LirModule(
    functions: [
      ...module.functions,
      LirFunction(read, sig, [body]),
    ],
    data: [
      ...module.data,
      LirData(table, Uint8List(8 * ordinal), writable: true),
    ],
    tables: module.tables,
    statics: module.statics,
    externals: module.externals,
    entries: module.entries,
    exports: {...module.exports, 'dartc_native_counts': read},
  );
}

typedef _Pair = (int from, int to);

/// Counts the dynamic operations in a workload. Each workload contributes the
/// same weight after normalization, regardless of its total compilation time.
final class _Workload(final int n) {
  late final work = List<int>.filled(n, 0);
  final calls = <_Pair, int>{};
  late final int total = work.fold(0, (a, b) => a + b);
}

final class ExecutionCosts({
  final int entry = 20,
  final double crossing = 14,
  final double reverseCrossing = 9.1,
});

/// Computes native versus compact placement from actual basic-block execution
/// frequencies and emitted native bytes. The native entry stride is part of
/// every compact function and the shared runtime has its own reserved bytes.
Set<String> placeProgram(
  LirModule module,
  List<BlockProfile> training,
  Map<String, int> nativeBytes,
  Set<String> required, {
  required int textBudget,
  required int sharedRuntimeBytes,
  required int entryBytes,
  required ExecutionCosts weights,
}) {
  final runs = _measure(module, training, weights);
  final n = module.functions.length;
  const scale = 1.0e12;
  final costs = <NativeCost>[], cross = <_Pair, double>{};
  for (final (i, f) in module.functions.indexed) {
    final weight = runs.fold(0.0, (s, r) => s + r.work[i] * scale / r.total);
    costs.add(
      NativeCost(
        nativeBytes[f.name]! - entryBytes,
        weight.round(),
        required: required.contains(f.name),
      ),
    );
  }
  for (final r in runs) {
    for (final e in r.calls.entries) {
      final visits = e.value * 4 * scale / r.total;
      cross.update(e.key, (v) => v + visits, ifAbsent: () => visits);
    }
  }
  final boundaries = [
    for (final e in cross.entries)
      BoundaryCost(
        e.key.$1,
        e.key.$2,
        (weights.crossing * e.value).round(),
        (weights.reverseCrossing * e.value).round(),
      ),
  ];
  final selected = selectNative(
    costs,
    boundaries,
    textBudget - sharedRuntimeBytes - n * entryBytes,
  );
  return {for (final i in selected) module.functions[i].name};
}

List<_Workload> _measure(
  LirModule module,
  List<BlockProfile> training,
  ExecutionCosts weights,
) {
  final ids = {for (final (i, f) in module.functions.indexed) f.name: i};
  final n = ids.length, runs = [for (final _ in training) _Workload(n)];
  var block = 0;
  for (final (i, f) in module.functions.indexed) {
    for (final b in f.blocks) {
      final end = b.terminator!;
      final operations = [
        ...b.instructions,
        if (end case Invoke(:final call)) call,
      ];
      // Quarter units preserve operand and phi traffic with integer sums.
      var cost =
          (1 + operations.length) * 4 +
          b.parameters.length +
          end.edges.fold<int>(0, (s, e) => s + e.arguments.length);
      final callees = <int>[];
      for (final op in operations) {
        if (op is Load || op is Store) cost += 4;
        if (op is CallIndirect) cost += 12;
        if (op is Alloc) cost += 8;
        if (op case Call(:final symbol)) {
          final j = ids[symbol];
          if (j != null && j != i) callees.add(j);
        }
      }
      if (identical(b, f.entry)) cost += weights.entry * 4;
      for (final (k, t) in training.indexed) {
        final hits = t.visits[block];
        if (hits == 0) continue;
        final run = runs[k];
        run.work[i] += cost * hits;
        for (final j in callees) {
          run.calls.update((i, j), (c) => c + hits, ifAbsent: () => hits);
        }
      }
      block++;
    }
  }
  if (training.any((p) => p.visits.length != block)) {
    throw StateError('Profile belongs to a different LIR module.');
  }
  return runs;
}

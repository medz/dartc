import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';

import 'compiler.dart';
import 'identity.dart';
import 'outline.dart';
import 'region_clone.dart';
import 'profile.dart';

/// The unexecuted connected components with a single entry and at most one
/// normal exit, including terminal subregions of larger components.
List<ColdRegion> _regions(
  LirFunction f,
  Set<int> visited,
  Map<LirBlock, int> sizes,
) {
  if (visited.isEmpty || visited.length == f.blocks.length) return [];
  final ids = {for (final (i, b) in f.blocks.indexed) b: i};
  final succ = [
    for (final b in f.blocks)
      [for (final e in b.terminator!.edges) ids[e.target]!],
  ];
  final pred = [for (final _ in f.blocks) <int>[]];
  for (final (i, targets) in succ.indexed) {
    for (final t in targets) {
      pred[t].add(i);
    }
  }
  final reaches = visited.toSet(), pending = visited.toList();
  while (pending.isNotEmpty) {
    for (final b in pred[pending.removeLast()]) {
      if (reaches.add(b)) pending.add(b);
    }
  }
  final out = <ColdRegion>[];
  for (final terminal in [false, true]) {
    final left = {
      for (var i = 0; i < f.blocks.length; i++)
        if (!(terminal ? reaches : visited).contains(i)) i,
    };
    while (left.isNotEmpty) {
      final first = left.first;
      left.remove(first);
      final part = {first}, work = [first];
      while (work.isNotEmpty) {
        final current = work.removeLast();
        for (final next in [...pred[current], ...succ[current]]) {
          if (left.remove(next)) {
            part.add(next);
            work.add(next);
          }
        }
      }
      final entries = [
        for (final b in part)
          if (pred[b].any((v) => !part.contains(v))) b,
      ];
      if (entries.length != 1) continue;
      final exits = {
        for (final b in part)
          for (final to in succ[b])
            if (!part.contains(to)) to,
      };
      if (terminal ? exits.isNotEmpty : exits.length != 1) continue;
      final bytes = part.fold(0, (s, i) => s + sizes[f.blocks[i]]!);
      if (bytes > 32) {
        out.add((
          entry: entries.single,
          blocks: part.toList()..sort(),
          bytes: bytes,
          exit: exits.firstOrNull,
        ));
      }
    }
  }
  return out;
}

Map<String, int> _sizes(EmittedCode code) {
  final order = code.functionNames.toList()
    ..sort((a, b) => code.functions[a]!.compareTo(code.functions[b]!));
  return {
    for (final (i, n) in order.indexed)
      n:
          (i + 1 == order.length
              ? code.text.length
              : code.functions[order[i + 1]]!) -
          code.functions[n]!,
  };
}

/// Measures the conditional native cost of every eligible function. A selected
/// native region pays for its helper entries. Keeping the whole function in
/// bytecode pays no extra thunks, and leaves its original control flow intact.
({CompactCompiler compiler, Set<String> native}) placeCompiler(
  CompactCompiler compiler,
  Target target,
  List<PortableProfile> measurements, {
  required int budget,
  required int reserved,
}) {
  final original = compiler.module, required = compiler.requiredNative();
  final hits = [
    for (final p in measurements) p.project(compiler.layout).profile,
  ];
  final bytes = <LirBlock, int>{},
      before = _sizes(emitCode(original, target: target, blockBytes: bytes));
  final stride = target.architecture == Architecture.arm64 ? 8 : 12;
  final variants = <String, List<LirFunction>>{};
  for (final (i, f) in original.functions.indexed) {
    final key = compiler.layout.functions[i];
    if (required.contains(f.name) ||
        !measurements.any((p) => p.knows(key)) ||
        measurements.any((p) => p.hasDifferentLayout(key))) {
      continue;
    }
    final visited = {
      for (var j = 0; j < f.blocks.length; j++)
        if (hits.any((p) => p.visits[key.start + j] != 0)) j,
    };
    final plan = _regions(f, visited, bytes);
    if (plan.isEmpty) continue;
    final split = outlineRegions(cloneRegionCandidate(f), plan);
    if (split.length > 1) variants[f.name] = split;
  }
  LirModule materialize(Set<String> apply) =>
      _materialize(original, variants, apply);
  final after = _sizes(
    emitCode(materialize(variants.keys.toSet()), target: target),
  );
  final costs = {...before};
  for (final e in variants.entries) {
    final cost = after[e.key]! + (e.value.length - 1) * stride;
    if (cost < costs[e.key]!) costs[e.key] = cost;
  }
  final native = placeProgram(
    original,
    hits,
    costs,
    required,
    textBudget: budget,
    sharedRuntimeBytes: reserved,
    entryBytes: stride,
    weights: ExecutionCosts(),
  );
  final applied = {
    for (final n in native)
      if (costs[n]! < before[n]!) n,
  };
  return (
    compiler: CompactCompiler(
      materialize(applied),
      compiler.members,
      compiler.bindings,
      compiler.standalone,
    ),
    native: native,
  );
}

LirModule _materialize(
  LirModule original,
  Map<String, List<LirFunction>> variants,
  Set<String> apply,
) => LirModule(
  functions: [
    for (final f in original.functions)
      if (apply.contains(f.name)) ...variants[f.name]! else f,
  ],
  data: original.data,
  statics: original.statics,
  externals: original.externals,
  tables: original.tables,
  entries: original.entries,
  exports: original.exports,
);

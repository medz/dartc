import 'package:dartc_compiler/lir.dart';

/// The original reference SSA values live at each possible collection.
Map<LirCall, List<int>> rootsAt(
  LirFunction f,
  Map<LirValue, int> regs,
  Map<LirBlock, int> blocks,
) {
  final stackmaps = <LirCall, List<int>>{};
  Iterable<int> refs(Iterable<LirValue> vs) => [
    for (final v in vs)
      if (v.type == LirType.ref) regs[v]!,
  ];
  Iterable<LirValue> terminatorInputs(LirTerminator t) => [
    ...t.inputs,
    for (final e in t.edges) ...e.arguments,
  ];

  final live = [for (final _ in f.blocks) <int>{}];
  final occurs = [for (final _ in f.blocks) <int>{}],
      killed = [for (final _ in f.blocks) <int>{}];
  for (final (n, b) in f.blocks.indexed) {
    final defs = killed[n], use = occurs[n];
    void read(Iterable<LirValue> input) {
      for (final id in refs(input)) {
        if (!defs.contains(id)) use.add(id);
      }
    }

    defs.addAll(refs(b.parameters));
    for (final ins in b.instructions) {
      read(ins.inputs);
      defs.addAll(refs([ins]));
    }
    final t = b.terminator!;
    if (t is Invoke) read(t.call.inputs);
    read(terminatorInputs(t));
  }
  bool changed;
  do {
    changed = false;
    for (final b in f.blocks.reversed) {
      final n = blocks[b]!, before = live[n].length;
      live[n].addAll(occurs[n]);
      for (final e in b.terminator!.edges) {
        live[n].addAll(
          live[blocks[e.target]!].where((v) => !killed[n].contains(v)),
        );
      }
      changed |= live[n].length != before;
    }
  } while (changed);
  for (final b in f.blocks) {
    final t = b.terminator!;
    final now = {
      for (final e in t.edges) ...live[blocks[e.target]!],
      ...refs(terminatorInputs(t)),
    };
    void inspect(LirInstruction i) {
      if (i.type == LirType.ref) now.remove(regs[i]);
      if (i is LirCall) stackmaps[i] = now.toList()..sort();
      now.addAll(refs(i.inputs));
    }

    if (t is Invoke) inspect(t.call);
    for (final i in b.instructions.reversed) {
      inspect(i);
    }
  }
  return stackmaps;
}

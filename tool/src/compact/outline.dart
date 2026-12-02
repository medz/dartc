import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/lir.dart';

import 'region_addresses.dart';

typedef ColdRegion = ({int entry, List<int> blocks, int bytes, int? exit});

/// Moves closed, single-entry regions into ordinary typed functions.
/// A call to a region has no source place: its observable calls retain the
/// places and inlined callers that were attached to them in the original LIR.
List<LirFunction> outlineRegions(
  LirFunction original,
  List<ColdRegion> regions,
) {
  final addresses = RegionAddresses(original);
  final removed = <LirBlock>{}, claimed = <LirBlock>{};
  final helpers = <LirFunction>[];
  for (final (entry: entryIndex, blocks: indices, :bytes, exit: exitIndex)
      in regions) {
    final entry = original.blocks[entryIndex];
    final members = {for (final i in indices) original.blocks[i]};
    final name = '${original.name}::region.$entryIndex';
    if (members.any(claimed.contains) || !addresses.canEnter(entry)) continue;
    final exit = exitIndex == null ? null : original.blocks[exitIndex];
    final helper = _split(original, entry, members, name, bytes, exit);
    if (helper == null) continue;
    helpers.add(helper);
    claimed.addAll(members);
    removed.addAll(members.where((b) => b != entry));
  }
  return [
    LirFunction(
      original.name,
      original.signature,
      original.blocks.where((b) => !removed.contains(b)),
      checksStack: original.checksStack,
      isEntered: original.isEntered,
      takesIsolate: original.takesIsolate,
    ),
    ...helpers,
  ];
}

Iterable<LirValue> _uses(LirBlock b) sync* {
  for (final op in b.instructions) {
    yield* op.inputs;
  }
  final end = b.terminator!;
  if (end case Invoke(:final call)) yield* call.inputs;
  yield* end.inputs;
  for (final e in end.edges) {
    yield* e.arguments;
  }
}

LirFunction? _split(
  LirFunction original,
  LirBlock entry,
  Set<LirBlock> region,
  String name,
  int originalBytes,
  LirBlock? exit,
) {
  final order = reversePostorder(
    entry,
    (b) => b.terminator!.edges.map((e) => e.target).where((s) => s != exit),
  );
  if (exit != null && region.any((b) => b.terminator is Return)) return null;
  if (order.length != region.length || !region.containsAll(order)) {
    throw StateError('Open control-flow region in ${original.name}.');
  }
  final defined = <LirValue>{
    for (final b in region) ...[...b.parameters, ...b.instructions],
  };
  final needed = {for (final b in order) ..._uses(b)}..removeAll(defined);
  final constants = needed
      .whereType<LirInstruction>()
      .where(
        (v) =>
            v is ConstInt ||
            v is ConstFloat ||
            v is ConstNull ||
            v is SymbolAddress ||
            v is StaticObject,
      )
      .toSet();
  final arguments = [
    ...entry.parameters,
    ...needed.where((v) => !constants.contains(v)),
  ];
  // The compact signature stores its arity in one byte. Estimate the
  // argument setup before measuring the alternate representation in full.
  if (arguments.length > 255 || originalBytes <= 32 + 4 * arguments.length) {
    return null;
  }
  final outputs = _outputs(original, entry, region, order, exit, defined);
  if (outputs == null) return null;
  final resultSlot = outputs.indexOf(null);
  if (outputs.where((v) => v == null).length > 1) return null;
  final resultType = exit == null
      ? original.signature.result
      : resultSlot < 0
      ? null
      : exit.parameters[resultSlot].type;
  final sig = LirSignature([for (final v in arguments) v.type!], resultType);
  final helper = _body(
    name,
    sig,
    entry,
    arguments,
    order,
    constants,
    exit,
    resultSlot,
  );
  entry.instructions.clear();
  entry.terminator = null;
  final result = entry.add(Call(name, sig, arguments));
  if (exit == null) {
    entry.end(Return(sig.result == null ? null : result));
  } else {
    entry.end(Jump(LirEdge(exit, [for (final v in outputs) v ?? result])));
  }
  return helper;
}

List<LirValue?>? _outputs(
  LirFunction original,
  LirBlock entry,
  Set<LirBlock> region,
  List<LirBlock> order,
  LirBlock? exit,
  Set<LirValue> defined,
) {
  final outputs = <LirValue?>[];
  final outgoing = [
    for (final b in order)
      for (final e in b.terminator!.edges)
        if (e.target == exit) e,
  ];
  final outside = exit == null
      ? const <LirValue>{}
      : {
          for (final b in original.blocks.where((b) => !region.contains(b)))
            ..._uses(b),
        };
  if (outside.any(
    (v) => defined.contains(v) && !entry.parameters.contains(v),
  )) {
    return null;
  }
  for (var i = 0; i < (exit?.parameters.length ?? 0); i++) {
    LirValue? firstValue;
    var fromHelper = false;
    for (final e in outgoing) {
      final implicit = e.target.parameters.length - e.arguments.length;
      if (i < implicit) {
        fromHelper = true;
        break;
      }
      final value = e.arguments[i - implicit];
      if (defined.contains(value) && !entry.parameters.contains(value)) {
        fromHelper = true;
        break;
      }
      if (firstValue != null && !identical(value, firstValue)) {
        fromHelper = true;
        break;
      }
      firstValue = value;
    }
    outputs.add(fromHelper ? null : firstValue);
  }
  return outputs;
}

LirFunction _body(
  String name,
  LirSignature sig,
  LirBlock entry,
  List<LirValue> arguments,
  List<LirBlock> order,
  Set<LirInstruction> constants,
  LirBlock? exit,
  int resultSlot,
) {
  final first = LirBlock(sig.parameters);
  final remap = <LirValue, LirValue>{
    for (final (i, v) in arguments.indexed) v: first.parameters[i],
  };
  for (final c in constants) {
    remap[c] = first.add(c);
  }
  final copies = {
    for (final b in order) b: LirBlock(b.parameters.map((p) => p.type)),
  };
  for (final b in order) {
    for (final (i, v) in b.parameters.indexed) {
      remap[v] = copies[b]!.parameters[i];
    }
  }
  if (exit != null) {
    final finish = LirBlock(exit.parameters.map((p) => p.type));
    finish.end(Return(resultSlot < 0 ? null : finish.parameters[resultSlot]));
    copies[exit] = finish;
  }
  first.end(
    Jump(
      LirEdge(copies[entry]!, first.parameters.take(entry.parameters.length)),
    ),
  );
  LirValue use(LirValue v) => remap[v]!;
  LirEdge edge(LirEdge e) => LirEdge(copies[e.target]!, e.arguments.map(use));
  for (final old in order) {
    final copy = copies[old]!;
    for (final ins in old.instructions) {
      remap[ins] = copy.add(rewriteOperands(ins, use, remap));
    }
    copy.end(rewriteEnd(old.terminator!, edge, use, remap));
  }
  return LirFunction(name, sig, [first, ...copies.values]);
}

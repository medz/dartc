part of '../dartc_lowering.dart';

/// Makes one block of each and the only one that leads to it, so that what
/// looks for operations next to each other finds them. A branch that only
/// chooses between one and zero gives the result of its comparison instead.
MirFunction _joinBlocks(MirFunction body) {
  final ops = body.operations;
  int? number(ValueId v) => switch (ops[v]) {
    IntLiteral(:final value) => value,
    _ => null,
  };
  bool isTest(ValueId v) => switch (ops[v]) {
    final op? => _comparesNumbers(op),
    null => false,
  };
  final ends = {
    for (final b in body.blocks)
      if (b.end case Branch(:final condition, :final yes, :final no)
          when yes.block == no.block &&
              yes.arguments.isNotEmpty &&
              isTest(condition) &&
              yes.arguments.indexed.every(
                (v) =>
                    v.$2 == no.arguments[v.$1] ||
                    number(v.$2) == 1 && number(no.arguments[v.$1]) == 0,
              ))
        b.id: Jump(
          Edge(yes.block, [
            for (final (i, v) in yes.arguments.indexed)
              v == no.arguments[i] ? v : condition,
          ]),
        ),
  };
  final entries = <BlockId, int>{body.blocks.first.id: 1};
  for (final b in body.blocks) {
    for (final edge in (ends[b.id] ?? b.end).edges) {
      entries[edge.block] = (entries[edge.block] ?? 0) + 1;
    }
  }
  final byId = body.blockTable;
  final names = <ValueId, ValueId>{}, joined = <BlockId>{};
  final blocks = <BasicBlock<MirOp>>[];
  // The only block that leads to another comes before it.
  for (final first in body.blocks) {
    if (joined.contains(first.id)) continue;
    final definitions = [...first.definitions];
    var end = ends[first.id] ?? first.end;
    while (true) {
      final edge = end.edges.singleOrNull;
      if (end is! Jump || edge == null || entries[edge.block] != 1) break;
      final next = byId[edge.block]!;
      if (next.cold != first.cold || next.id == first.id) break;
      for (final (i, parameter) in next.parameters.indexed) {
        names[parameter] = edge.arguments[i];
      }
      definitions.addAll(next.definitions);
      joined.add(next.id);
      end = ends[next.id] ?? next.end;
    }
    blocks.add(first.changed(definitions: definitions, end: end));
  }
  if (joined.isEmpty && ends.isEmpty) return body;
  ValueId use(ValueId v) {
    for (var next = names[v]; next != null; next = names[v]) {
      v = next;
    }
    return v;
  }

  return body.withBlocks([for (final b in blocks) b.reading(use)]);
}

part of '../dartc_optimize.dart';

/// An empty continue path can skip a whole run. Keep the header's
/// original index as the result, so the loop body and exit see exactly
/// the same values, including when the first test already fails.
MirFunction scanByteRuns(MirFunction body) {
  late final blocks = {for (final b in body.blocks) b.id: b};
  late final incoming = _predecessors(body);
  final changes = <BlockId, BasicBlock<MirOp>>{};
  late var fresh = body.valueLimit;
  for (final range in IndexRanges.analyze(body)) {
    for (final header in body.blocks) {
      if (changes.containsKey(header.id) || header.parameters.isEmpty) continue;
      final test = header.end;
      if (test is! Branch || header.definitions.length != 1) continue;
      final (id, cmp) = header.definitions.single;
      if (cmp is! IntLess || test.condition != id) continue;
      final (index, edge) = cmp.right == range.length
          ? (cmp.left, test.yes)
          : cmp.left == range.last
          ? (cmp.right, test.no)
          : (null, null);
      if (index == null ||
          edge == null ||
          !header.parameters.contains(index) ||
          !range.holds(header.id, index, .nonnegative)) {
        continue;
      }
      final read = _testByte(edge, blocks, incoming);
      if (read == null || changes.containsKey(read.id)) continue;
      final (value, load) = read.definitions.single;
      final branch = read.end as Branch;
      if (load is! ReadByte ||
          load.index != index ||
          range._ops[load.list] is! NewByteList ||
          (range._ops[load.list] as NewByteList).length != range.length ||
          !_onlyTest(body, read, value) ||
          !_incrementsOnly(header, index, branch.yes, blocks)) {
        continue;
      }

      final start = ValueId(fresh++);
      changes[header.id] = BasicBlock(
        header.id,
        [for (final p in header.parameters) p == index ? start : p],
        [
          (
            index,
            ScanBytes(
              load.list,
              start,
              range.length,
              _binaryBytes(body, load.list, range._ops),
            ),
          ),
          ...header.definitions,
        ],
        test,
        cold: header.cold,
      );
      changes[read.id] = BasicBlock(read.id, [], [], Jump(branch.no));
    }
  }
  if (changes.isEmpty) return body;
  return body.withBlocks(
    _reachable(body.blocks.map((b) => changes[b.id] ?? b)),
  );
}

// A unique incoming edge prevents jumping into the middle of the test.
BasicBlock<MirOp>? _testByte(
  Edge edge,
  Map<BlockId, BasicBlock<MirOp>> blocks,
  Map<BlockId, List<BasicBlock<MirOp>>> incoming,
) {
  var next = edge;
  while (true) {
    final block = blocks[next.block]!;
    if (block.parameters.isNotEmpty || incoming[block.id]?.length != 1) {
      return null;
    }
    final end = block.end;
    if (end is Branch &&
        block.definitions.length == 1 &&
        block.definitions.single.$1 == end.condition) {
      return block;
    }
    if (end is! Jump || block.definitions.isNotEmpty) return null;
    next = end.edge;
  }
}

bool _onlyTest(MirFunction f, BasicBlock<MirOp> read, ValueId value) {
  for (final b in f.blocks) {
    if (b.definitions.any((d) => mirInputs(d.$2).contains(value)) ||
        b.end.edges.any((e) => e.arguments.contains(value))) {
      return false;
    }
    if (b.end case Branch(:final condition)
        when b != read && condition == value) {
      return false;
    }
    if (b.end case Return(value: final v) when v == value) return false;
  }
  return true;
}

// A zeroed byte array stays binary if the allocation has no aliases
// and every possible write supplies a literal zero or one.
bool _binaryBytes(MirFunction f, ValueId list, Map<ValueId, MirOp> ops) {
  for (final b in f.blocks) {
    for (final (_, op) in b.definitions) {
      if (!mirInputs(op).contains(list)) continue;
      if (op is ReadByte && op.list == list) continue;
      if (op is FillBits && op.list == list) continue;
      if (op is WriteByte &&
          op.list == list &&
          (_literalIs(ops[op.value], 0) || _literalIs(ops[op.value], 1))) {
        continue;
      }
      return false;
    }
    if (b.end.edges.any((e) => e.arguments.contains(list))) return false;
    if (b.end case Return(:final value) when value == list) return false;
    if (b.end case Branch(:final condition) when condition == list) {
      return false;
    }
  }
  return true;
}

// Bind parameters simultaneously. The only change on the edge back to
// the test must be index+1. Every operation on that path must be pure.
bool _incrementsOnly(
  BasicBlock<MirOp> header,
  ValueId index,
  Edge edge,
  Map<BlockId, BasicBlock<MirOp>> blocks,
) {
  final visited = <BlockId>{};
  final aliases = <ValueId, ValueId>{};
  ValueId read(ValueId v) => aliases[v] ?? v;
  final ones = <ValueId>{}, increments = <ValueId>{};
  while (edge.block != header.id) {
    final b = blocks[edge.block]!;
    if (!visited.add(b.id) || b.end is! Jump) return false;
    final args = edge.arguments.map(read).toList();
    for (final (i, p) in b.parameters.indexed) {
      aliases[p] = args[i];
    }
    for (final (v, op) in b.definitions) {
      if (op is IntLiteral && op.value == 1) {
        ones.add(v);
      } else if (op is IntAdd &&
          read(op.left) == index &&
          ones.contains(read(op.right))) {
        increments.add(v);
      } else {
        return false;
      }
    }
    edge = (b.end as Jump).edge;
  }
  for (final (i, p) in header.parameters.indexed) {
    final v = read(edge.arguments[i]);
    if (p == index ? !increments.contains(v) : p != v) return false;
  }
  return true;
}

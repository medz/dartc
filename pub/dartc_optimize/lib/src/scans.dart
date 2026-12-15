part of '../dartc_optimize.dart';

/// An empty continue path can skip a whole run. Keep the header's
/// original index as the result, so the loop body and exit see exactly
/// the same values, including when the first test already fails.
MirFunction _scanByteRuns(MirFunction body) {
  final changes = <BlockId, BasicBlock<MirOp>>{};
  late var fresh = body.valueLimit;
  for (final range in IndexRanges.analyze(body)) {
    final graph = range._graph;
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
      final read = graph._testByte(edge);
      if (read == null || changes.containsKey(read.id)) continue;
      final (value, load) = read.definitions.single;
      final branch = read.end as Branch;
      if (load is! ReadByte ||
          load.index != index ||
          !range._covers(load.list) ||
          !graph._onlyTest(read, value) ||
          !graph._advances(header, index, branch.yes)) {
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
              graph._binaryBytes(load.list),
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
typedef _RowPath = ({ValueId hit, Set<BlockId> from});

extension on _LoopGraph {
  BasicBlock<MirOp>? _testByte(Edge edge) {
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

  bool _onlyTest(BasicBlock<MirOp> read, ValueId value) {
    for (final b in body.blocks) {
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
  // A row proof also needs a single writer. Its other reads may
  // include the search and count introduced by earlier passes.
  bool _binaryBytes(ValueId list, {BasicBlock<MirOp>? writer}) {
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        if (!mirInputs(op).contains(list)) continue;
        if (op is ReadByte && op.list == list) continue;
        if (writer != null) {
          if (b == writer) continue;
          if (op is ScanBytes && op.list == list) continue;
          if (op is CountZeroBytes && op.list == list) continue;
          return false;
        }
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

  // Bind parameters simultaneously. A scan can skip only a pure
  // increment. A table row keeps the arithmetic on the return path
  // and can advance from a search hit, with no other incoming edges.
  bool _advances(
    BasicBlock<MirOp> header,
    ValueId index,
    Edge edge, {
    _RowPath? row,
  }) {
    var from = row?.from;
    final source = row?.hit ?? index;
    final visited = <BlockId>{};
    final aliases = <ValueId, ValueId>{};
    ValueId read(ValueId v) => aliases[v] ?? v;
    final ones = <ValueId>{}, increments = <ValueId>{};
    while (edge.block != header.id) {
      final b = blocks[edge.block]!;
      if (!visited.add(b.id) || b.end is! Jump) return false;
      if (row != null) {
        final sources = incoming[b.id]!;
        final allowed = from!;
        if (sources.length != allowed.length ||
            sources.any((p) => !allowed.contains(p.id))) {
          return false;
        }
        from = {b.id};
      }
      final args = edge.arguments.map(read).toList();
      for (final (i, p) in b.parameters.indexed) {
        aliases[p] = args[i];
      }
      for (final (v, op) in b.definitions) {
        if (op is IntLiteral && op.value == 1) {
          ones.add(v);
        } else if (op is IntAdd) {
          if (read(op.left) == source && ones.contains(read(op.right))) {
            increments.add(v);
          } else if (row == null) {
            return false;
          }
        } else {
          return false;
        }
      }
      edge = (b.end as Jump).edge;
    }
    for (final (i, p) in header.parameters.indexed) {
      final v = read(edge.arguments[i]);
      if (p == index) {
        if (!increments.contains(v)) return false;
      } else if (row == null && p != v) {
        return false;
      }
    }
    return true;
  }
}

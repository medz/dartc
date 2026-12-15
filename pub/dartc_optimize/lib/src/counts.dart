part of '../dartc_optimize.dart';

MirFunction _byteLoops(MirFunction f) {
  for (final b in f.blocks) {
    for (final (_, op) in b.definitions) {
      if (op is NewByteList) {
        final runs = fillBitRuns(simplifyIndexChecks(f));
        return reduceProductWrites(scanByteRuns(runs));
      }
    }
  }
  return f;
}

/// Once a test against an invariant holds at a hit, it holds at every
/// later hit. Count the remaining zeros together if this path does nothing
/// else. A successful byte allocation bounds even twice the last index.
MirFunction countZeroSuffixes(MirFunction body) {
  final blocks = {for (final b in body.blocks) b.id: b};
  final invariant = {
    ...body.parameters,
    for (final (id, _) in body.blocks.first.definitions) id,
  };
  final gates = <BlockId, BasicBlock<MirOp>>{};
  final incoming = _predecessors(body);
  var next = body.valueLimit;
  var label = blocks.keys.fold(0, (n, k) => n > k.index ? n : k.index + 1);
  ValueId fresh() => ValueId(next++);
  for (final b in body.blocks) {
    final end = b.end;
    if (b.parameters.length != 2 ||
        end is! Branch ||
        b.definitions.length != 2) {
      continue;
    }
    final (hit, scan) = b.definitions.first;
    final (cmp, check) = b.definitions.last;
    final exit = blocks[end.yes.block]!;
    final ret = exit.end;
    if (scan is! ScanBytes ||
        !scan.binary ||
        !b.parameters.contains(scan.start) ||
        check is! IntLess ||
        cmp != end.condition ||
        check.right != hit ||
        exit.parameters.isNotEmpty ||
        exit.definitions.isNotEmpty ||
        ret is! Return ||
        !b.parameters.contains(ret.value) ||
        ret.value == scan.start) {
      continue;
    }
    final source = body.blocks.first.definitions;
    final len = source.where((d) => d.$1 == scan.length).firstOrNull?.$2;
    if (len is! IntAdd ||
        len.left != check.left ||
        !source.any((d) => d.$1 == len.right && _literalIs(d.$2, 1))) {
      continue;
    }
    final test = _countPath(
      blocks,
      b,
      hit,
      scan.start,
      ret.value,
      end.no,
      invariant,
      incoming,
    );
    if (test == null) continue;
    final zeros = fresh(), total = fresh();
    gates[test] = BasicBlock(BlockId(label++), [], [
      (zeros, CountZeroBytes(scan.list, hit, scan.length)),
      (total, IntAdd(ret.value, zeros)),
    ], Return(total));
  }
  return gates.isEmpty ? body : _insertCounters(body, gates);
}

MirFunction _insertCounters(
  MirFunction body,
  Map<BlockId, BasicBlock<MirOp>> gates,
) {
  final out = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    final count = gates[b.id];
    if (count == null) {
      out.add(b);
    } else {
      final gate = b.end as Branch;
      out.add(
        BasicBlock(
          b.id,
          b.parameters,
          b.definitions,
          Branch(gate.condition, Edge(count.id), gate.no),
          cold: b.cold,
        ),
      );
      out.add(count);
    }
  }
  return body.withBlocks(_reachable(out));
}

enum _CountTerm() {
  hit,
  sum,
  one,
  next,
  raised,
  twice,
}

/// Follow jumps and one monotone true edge. Simultaneous parameter
/// assignment preserves aliases. Visiting a block twice ends the search.
BlockId? _countPath(
  Map<BlockId, BasicBlock<MirOp>> blocks,
  BasicBlock<MirOp> header,
  ValueId hit,
  ValueId index,
  ValueId sum,
  Edge edge,
  Set<ValueId> invariant,
  Map<BlockId, List<BasicBlock<MirOp>>> incoming,
) {
  final values = <ValueId, _CountTerm?>{hit: .hit, sum: .sum};
  final seen = <BlockId>{};
  BlockId? gate;
  while (true) {
    final b = blocks[edge.block]!;
    if (!seen.add(b.id)) return null;
    final args = [for (final v in edge.arguments) values[v]];
    for (final (i, p) in b.parameters.indexed) {
      values[p] = args[i];
    }
    if (b.id == header.id) {
      return values[index] == .next && values[sum] == .raised ? gate : null;
    }
    if (gate == null && incoming[b.id]?.length != 1) return null;
    if (b.end case Branch(:final condition, :final yes)) {
      if (gate != null || b.definitions.length != 1) return null;
      final (id, op) = b.definitions.single;
      if (id != condition || op is! IntLess || !invariant.contains(op.left)) {
        return null;
      }
      final term = values[op.right];
      if (term != .hit && term != .twice) return null;
      gate = b.id;
      edge = yes;
      continue;
    }
    for (final (id, op) in b.definitions) {
      if (op is IntLiteral && op.value == 1) {
        values[id] = .one;
      } else if (op is IntAdd) {
        values[id] = switch ((values[op.left], values[op.right])) {
          (.hit, .hit) => .twice,
          (.hit, .one) || (.one, .hit) => .next,
          (.sum, .one) || (.one, .sum) => .raised,
          _ => null,
        };
      } else {
        return null;
      }
    }
    final end = b.end;
    if (end is! Jump) return null;
    edge = end.edge;
  }
}

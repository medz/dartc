import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/hir.dart';

/// Lets jumps in [blocks] go past blocks that only branch, where it is known
/// which way.
void threadJumps(List<HirBlock> blocks) {
  final outside = _usedOutside(blocks);
  bool canPass(HirBlock block) =>
      block.instructions.isEmpty &&
      block.terminator is HirBranch &&
      !block.parameters.any(outside.contains);
  for (final block in blocks) {
    final end = block.terminator!;
    if (end is! HirJump && end is! HirBranch) continue;
    final edges = [for (final edge in end.edges) _thread(edge, canPass)];
    if (edges.indexed.every((e) => identical(e.$2, end.edges[e.$1]))) continue;
    block.terminator = switch (end) {
      HirBranch(:final condition) => HirBranch(condition, edges[0], edges[1]),
      _ => HirJump(edges.single),
    };
  }
}

/// The parameters of [blocks] that other blocks use.
Set<HirParameter> _usedOutside(List<HirBlock> blocks) {
  final owners = {
    for (final block in blocks)
      for (final parameter in block.parameters) parameter: block,
  };
  final result = <HirParameter>{};
  for (final block in blocks) {
    void use(HirValue value) {
      if (value is HirParameter && owners[value] != block) result.add(value);
    }

    for (final instruction in block.instructions) {
      instruction.inputs.forEach(use);
    }
    final end = block.terminator!;
    end.inputs.forEach(use);
    for (final edge in end.edges) {
      edge.arguments.forEach(use);
    }
  }
  return result;
}

HirEdge _thread(HirEdge edge, bool Function(HirBlock block) canPass) {
  var current = edge;
  // Blocks that go round and round are not followed.
  for (var i = 0; i < 4; i++) {
    final target = current.target;
    if (!canPass(target)) break;
    final branch = target.terminator! as HirBranch;
    HirValue of(HirValue value) {
      final index = target.parameters.indexWhere((p) => identical(p, value));
      return index < 0 ? value : current.arguments[index];
    }

    final condition = of(branch.condition);
    if (condition is! HirConst) break;
    final next = condition.value == true ? branch.ifTrue : branch.ifFalse;
    current = HirEdge(next.target, next.arguments.map(of).toList());
  }
  return current;
}

/// A block that edges go past: how it branches, and the way out after which
/// its parameters are used, if they are.
typedef Decided = ({HirBranch branch, HirBlock? using});

/// The blocks among those of [dominators] that only branch on a parameter that
/// every edge into them gives as a constant, so that each edge can go on past
/// them.
///
/// Each way out is the only edge into its block, and only blocks after one of
/// those use the parameters, so that the parameters can be given to it alone.
Map<HirBlock, Decided> decidedBranches(Dominators<HirBlock> dominators) {
  final order = dominators.order;
  final rank = {for (final (i, block) in order.indexed) block: i};
  final entering = <HirBlock, List<(HirBlock, HirEdge)>>{};
  final users = <HirParameter, Set<HirBlock>>{};
  for (final block in order) {
    final end = block.terminator!;
    for (final edge in end.edges) {
      (entering[edge.target] ??= []).add((block, edge));
    }
    for (final value in [
      for (final instruction in block.instructions) ...instruction.inputs,
      ...end.inputs,
      for (final edge in end.edges) ...edge.arguments,
    ]) {
      if (value is HirParameter) (users[value] ??= {}).add(block);
    }
  }
  final decided = <HirBlock, Decided>{};
  bool isPassed(HirBlock block) => switch (entering[block]!) {
    [(final before, _)] => decided.containsKey(before),
    _ => false,
  };
  for (final block in order.skip(1)) {
    if (block.instructions.isNotEmpty || isPassed(block)) continue;
    if (block.terminator case final HirBranch branch
        when branch.condition is HirParameter) {
      final index = block.parameters.indexOf(branch.condition as HirParameter);
      final ways = [branch.ifTrue.target, branch.ifFalse.target];
      bool isConstant((HirBlock, HirEdge) entry) => switch (entry) {
        (HirBlock(terminator: HirJump() || HirBranch()) && final before, _) =>
          rank[before]! < rank[block]! && entry.$2.arguments[index] is HirConst,
        _ => false,
      };
      if (index < 0 ||
          ways[0] == ways[1] ||
          ways.any((way) => entering[way]!.length != 1) ||
          !entering[block]!.every(isConstant)) {
        continue;
      }
      final outside = {
        for (final parameter in block.parameters) ...?users[parameter],
      }..remove(block);
      final using = ways.where(
        (way) => outside.every((user) => dominators.dominates(way, user)),
      );
      if (outside.isEmpty) {
        decided[block] = (branch: branch, using: null);
      } else if (using.isNotEmpty) {
        decided[block] = (branch: branch, using: using.first);
      }
    }
  }
  return decided;
}

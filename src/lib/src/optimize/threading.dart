import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/hir.dart';

/// Lets jumps in [blocks] go past blocks that only branch, where it is known
/// which way.
void threadJumps(List<HirBlock> blocks) {
  if (!blocks.any(_onlyBranches)) return;
  final outside = _usersOutside(blocks);
  bool canPass(HirBlock block) =>
      _onlyBranches(block) && !outside.containsKey(block);
  for (final block in blocks) {
    final end = block.terminator!;
    if (end is HirJump) {
      final edge = _thread(end.edge, canPass);
      if (edge != end.edge) block.terminator = HirJump(edge);
    } else if (end is HirBranch) {
      final yes = _thread(end.ifTrue, canPass);
      final no = _thread(end.ifFalse, canPass);
      if (yes != end.ifTrue || no != end.ifFalse) {
        block.terminator = HirBranch(end.condition, yes, no);
      }
    }
  }
}

bool _onlyBranches(HirBlock block) =>
    block.instructions.isEmpty && block.terminator is HirBranch;

/// Other blocks that need a parameter of a branch we might bypass.
Map<HirBlock, Set<HirBlock>> _usersOutside(List<HirBlock> blocks) {
  final owners = {
    for (final block in blocks)
      if (_onlyBranches(block))
        for (final parameter in block.parameters) parameter: block,
  };
  if (owners.isEmpty) return const {};
  final result = <HirBlock, Set<HirBlock>>{};
  for (final block in blocks) {
    void use(HirValue value) {
      if (value is HirParameter) {
        if (owners[value] case final owner? when owner != block) {
          (result[owner] ??= {}).add(block);
        }
      }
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
  if (!order.any(
    (block) => _onlyBranches(block) && block.parameters.isNotEmpty,
  )) {
    return const {};
  }
  final rank = {for (final (i, block) in order.indexed) block: i};
  final entering = <HirBlock, List<(HirBlock, HirEdge)>>{};
  late final users = _usersOutside(order);
  for (final block in order) {
    final end = block.terminator!;
    for (final edge in end.edges) {
      (entering[edge.target] ??= []).add((block, edge));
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
      final outside = users[block];
      if (outside == null) {
        decided[block] = (branch: branch, using: null);
      } else {
        for (final way in ways) {
          if (outside.every((user) => dominators.dominates(way, user))) {
            decided[block] = (branch: branch, using: way);
            break;
          }
        }
      }
    }
  }
  return decided;
}

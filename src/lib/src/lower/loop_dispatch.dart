import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/hir.dart';

/// Follows direct calls from loop latch dominators to their physical callees.
Set<HirFunction> latchCallees(
  Iterable<HirFunction> bodies,
  Map<HirFunction, HirFunction> aliases,
) {
  final reached = <HirFunction>{};
  final pending = <HirFunction>[];
  void enqueue(HirFunction target) {
    final owner = aliases[target] ?? target;
    if (reached.add(owner)) pending.add(owner);
  }

  for (final function in bodies) {
    if (reached.contains(function)) continue;
    Set<HirBlock>? repeats;
    for (final (block, target) in _directCalls(function)) {
      if ((repeats ??= _latchDominators(function)).contains(block)) {
        enqueue(target);
      }
    }
  }
  for (var index = 0; index < pending.length; index++) {
    for (final (_, target) in _directCalls(pending[index])) {
      enqueue(target);
    }
  }
  return reached;
}

Iterable<(HirBlock, HirFunction)> _directCalls(HirFunction function) sync* {
  for (final block in function.blocks) {
    for (final instruction in block.instructions) {
      if (instruction case HirCall(target: final HirFunction target)) {
        yield (block, target);
      }
    }
    if (block.terminator case HirInvoke(
      call: HirCall(target: final HirFunction target),
    )) {
      yield (block, target);
    }
  }
}

Iterable<HirBlock> _successors(HirBlock block) =>
    block.terminator!.edges.map((edge) => edge.target);

/// Finds the blocks in cycles using both outcomes of an invocation.
Set<HirBlock> cyclicBlocks(HirFunction function) {
  final order = reversePostorder(function.entry, _successors);
  final predecessors = <HirBlock, List<HirBlock>>{};
  for (final block in order) {
    for (final next in _successors(block)) {
      (predecessors[next] ??= []).add(block);
    }
  }
  final seen = <HirBlock>{};
  final cycles = <HirBlock>{};
  final component = <HirBlock>[];
  for (final root in order) {
    if (!seen.add(root)) continue;
    component.add(root);
    for (var index = 0; index < component.length; index++) {
      for (final previous in predecessors[component[index]] ?? const []) {
        if (seen.add(previous)) component.add(previous);
      }
    }
    if (component.length > 1 || predecessors[root]?.contains(root) == true) {
      cycles.addAll(component);
    }
    component.clear();
  }
  return cycles;
}

/// Finds blocks on the dominator paths from natural-loop headers to latches.
Set<HirBlock> _latchDominators(HirFunction function) {
  final dominators = Dominators(function.entry, _successors);
  final order = dominators.order;
  final rank = {for (final (index, block) in order.indexed) block: index};
  final parents = [
    for (final block in order) rank[dominators.parentOf(block)]!,
  ];
  final (starts, sizes) = _dominanceIntervals(parents);
  final headers = List.filled(order.length, order.length);
  for (final (latch, block) in order.indexed) {
    for (final next in _successors(block)) {
      final header = rank[next]!;
      final offset = starts[latch] - starts[header];
      if (offset >= 0 && offset < sizes[header] && header < headers[latch]) {
        headers[latch] = header;
      }
    }
  }

  final repeats = <HirBlock>{};
  for (var block = order.length - 1; block >= 0; block--) {
    final header = headers[block];
    if (header == order.length) continue;
    repeats.add(order[block]);
    final parent = parents[block];
    if (block != header && header < headers[parent]) headers[parent] = header;
  }
  return repeats;
}

/// Assigns a contiguous interval to each subtree of the dominator tree.
(List<int>, List<int>) _dominanceIntervals(List<int> parents) {
  final sizes = List.filled(parents.length, 1);
  for (var block = parents.length - 1; block > 0; block--) {
    sizes[parents[block]] += sizes[block];
  }
  final starts = List.filled(parents.length, 0);
  final used = List.filled(parents.length, 1);
  for (var block = 1; block < parents.length; block++) {
    final parent = parents[block];
    starts[block] = starts[parent] + used[parent];
    used[parent] += sizes[block];
  }
  return (starts, sizes);
}

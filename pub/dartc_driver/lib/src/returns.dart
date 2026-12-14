part of '../dartc_driver.dart';

final _commandServiceFrames = {
  argumentAt: wordServiceFrameBound(readArgument()),
  parseArgument: wordServiceFrameBound(parseCommandInteger()),
  findProperty: wordServiceFrameBound(propertySearch()),
  detachEvents: wordServiceFrameBound(eventRemoval()),
  consoleLine: consoleFrameBound(),
  getConsoleHook: integerFrameBound(
    consoleHook(getConsoleHook, writable: true),
  ),
  setConsoleHook: integerFrameBound(
    consoleHook(setConsoleHook, writable: true),
  ),
  decimalText: integerFrameBound(formatDecimal()),
};

bool _knownStackOp(MirOp op) =>
    isNonthrowingScalarOp(op) ||
    op is StringLiteral ||
    op is IntToString ||
    op is IntegerText ||
    op is ListLength ||
    op is FunctionReference;

/// Propagates termination, storage effects and maximum native stack use
/// from each returning callee to its callers.
({Set<Declaration> total, Set<Declaration> pure, Set<Declaration> boundedStack})
_integerReturns(
  Iterable<MirFunction> functions, {
  int Function(Declaration)? frameBytes,
  int Function(Declaration)? serviceFrames,
  Map<Declaration, int>? knownStackFrames,
}) {
  // Typed catches keep their exception behavior. They need a stack proof
  // without claiming the console and string operations are pure or total.
  final stackOnly = knownStackFrames != null;
  final allows = stackOnly ? _knownStackOp : isNonthrowingScalarOp;
  final uses = <Declaration, List<Declaration>>{};
  final missing = <Declaration, int>{}, ready = <Declaration>[];
  final stateful = <Declaration>{}, selfCalls = <Declaration>{};
  final calleePeaks = <Declaration, int>{};
  for (final body in functions) {
    final calls = body.callees.toSet(), id = body.declaration;
    // A loop reuses the same native frame. Termination and the ordering
    // argument for recursive calls still require a forward graph.
    final forward = !stackOnly || calls.contains(id);
    if (body.blocks.any(
      (b) =>
          forward && b.end.edges.any((e) => e.block.index <= b.id.index) ||
          b.definitions.any((d) => !allows(d.$2)),
    )) {
      continue;
    }
    if (serviceFrames != null) calleePeaks[id] = serviceFrames(id);
    if (knownStackFrames != null) {
      if (body.blocks.any(
        (b) => b.definitions.any(
          (d) => d.$2 is IntToString || d.$2 is IntegerText,
        ),
      )) {
        calls.add(decimalText);
      }
      calls.removeWhere((target) {
        final bytes = knownStackFrames[target];
        if (bytes == null) return false;
        final previous = calleePeaks[id] ?? 0;
        if (bytes > previous) calleePeaks[id] = bytes;
        return true;
      });
    }
    if (calls.remove(id)) {
      if (!_boundedRecursion(body)) continue;
      selfCalls.add(id);
    }
    if (body.bindingWords.isNotEmpty) stateful.add(id);
    if (calls.isEmpty) ready.add(id);
    missing[id] = calls.length;
    for (final target in calls) {
      (uses[target] ??= []).add(id);
    }
  }
  final total = <Declaration>{}, boundedStack = <Declaration>{};
  while (ready.isNotEmpty) {
    final next = ready.removeLast();
    total.add(next);
    var peak = calleePeaks.remove(next) ?? 0;
    if (frameBytes != null && peak <= _uncheckedStackBytes) {
      peak += (selfCalls.contains(next) ? 3 : 1) * frameBytes(next);
      if (peak <= _uncheckedStackBytes) boundedStack.add(next);
    }
    for (final caller in uses[next] ?? const <Declaration>[]) {
      if (stateful.contains(next)) stateful.add(caller);
      if (peak > (calleePeaks[caller] ?? 0)) calleePeaks[caller] = peak;
      final left = missing[caller]! - 1;
      missing[caller] = left;
      if (left == 0) ready.add(caller);
    }
  }
  return (
    total: stackOnly ? const {} : total,
    pure: stackOnly ? const {} : total.difference(stateful),
    boundedStack: boundedStack,
  );
}

/// A pair of integer arguments has three possible orderings. If every
/// recursive call moves strictly in one direction, nesting is bounded by three.
bool _boundedRecursion(MirFunction body) {
  final tests = {
    for (final block in body.blocks)
      for (final (id, op) in block.definitions)
        if (op is IntLess) id: op,
  };
  final parameters = body.parameters;
  final pairs = {
    for (final test in tests.values)
      if (parameters.contains(test.left) &&
          parameters.contains(test.right) &&
          test.left != test.right)
        (test.left, test.right),
  };
  return pairs.any((pair) => _orderedCalls(body, tests, pair.$1, pair.$2));
}

bool _orderedCalls(
  MirFunction body,
  Map<ValueId, IntLess> tests,
  ValueId first,
  ValueId second,
) {
  final firstIndex = body.parameters.indexOf(first);
  final secondIndex = body.parameters.indexOf(second);
  final blocks = {for (final block in body.blocks) block.id: block};
  var rises = true, falls = true;
  for (final order in const [-1, 0, 1]) {
    int? compare(ValueId left, ValueId right) {
      if (left == right) return 0;
      if (left == first && right == second) return order;
      if (left == second && right == first) return -order;
      return null;
    }

    final pending = [body.blocks.first.id], seen = <BlockId>{};
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!seen.add(id)) continue;
      final block = blocks[id]!;
      for (final (_, op) in block.definitions) {
        if (op is! StaticCall || op.target != body.declaration) continue;
        final next = compare(
          op.arguments[firstIndex],
          op.arguments[secondIndex],
        );
        if (next == null) return false;
        rises = rises && next > order;
        falls = falls && next < order;
        if (!rises && !falls) return false;
      }
      if (block.end case Branch(:final condition, :final yes, :final no)) {
        final test = tests[condition];
        final sign = test == null ? null : compare(test.left, test.right);
        if (sign != null) {
          pending.add(sign < 0 ? yes.block : no.block);
          continue;
        }
      }
      for (final edge in block.end.edges) {
        pending.add(edge.block);
      }
    }
  }
  return true;
}

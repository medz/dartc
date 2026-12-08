import 'ssa.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

sealed class MirOp();

final class IntLiteral(final int value) extends MirOp;

final class NullLiteral() extends MirOp;

final class StringLiteral(final String text) extends MirOp;

/// Converts a native Dart integer to its decimal string.
final class IntToString(final int value) extends MirOp;

final class IsNull(final int value) extends MirOp;

final class FunctionReference(final Declaration target) extends MirOp;

/// Invokes a resolved function value with positional arguments.
final class Invoke(final int function, final List<int> arguments) extends MirOp;

/// The sum, wrapped to 64 bits.
final class IntAdd(final int left, final int right) extends MirOp;

final class IntSubtract(final int left, final int right) extends MirOp;

final class IntLess(final int left, final int right) extends MirOp;

/// A word of a library variable in the current isolate. A lazy variable
/// also has a word recording whether it has been bound.
typedef BindingWord = ({Declaration getter, bool bound});

final class ReadBinding(final BindingWord word) extends MirOp;

final class WriteBinding(final BindingWord word, final int value) extends MirOp;

final class ListLength(final int list) extends MirOp;

/// Calls a top-level function with positional arguments.
final class StaticCall(final Declaration target, Iterable<int> arguments)
    extends MirOp {
  final List<int> arguments = .unmodifiable(arguments);
}

extension MirCalls on MirFunction {
  Iterable<BindingWord> get bindingWords sync* {
    for (final block in blocks) {
      for (final (_, op) in block.definitions) {
        if (op case ReadBinding(:final word) || WriteBinding(:final word)) {
          yield word;
        }
      }
    }
  }

  /// The functions that this one calls.
  Iterable<Declaration> get callees => {
    for (final block in blocks)
      for (final (_, operation) in block.definitions)
        if (operation
            case StaticCall(:final target) || FunctionReference(:final target))
          target,
  };
}

/// Integer calls proven to return, and those independent of isolate storage.
/// Bounded self-calls are checked locally before effects propagate to callers.
({Set<Declaration> total, Set<Declaration> pure}) returningIntegerFunctions(
  Iterable<MirFunction> functions,
) {
  final uses = <Declaration, List<Declaration>>{};
  final missing = <Declaration, int>{}, ready = <Declaration>[];
  final stateful = <Declaration>{};
  for (final body in functions) {
    if (!body.blocks.every(
      (b) =>
          b.end.edges.every((e) => e.block > b.id) &&
          b.definitions.every(
            (d) => switch (d.$2) {
              IntLiteral() ||
              IntAdd() ||
              IntSubtract() ||
              IntLess() ||
              StaticCall() ||
              ReadBinding() ||
              WriteBinding() => true,
              _ => false,
            },
          ),
    )) {
      continue;
    }
    final calls = body.callees.toSet(), id = body.declaration;
    if (calls.remove(id) && !_boundedRecursion(body)) continue;
    if (body.bindingWords.isNotEmpty) stateful.add(id);
    if (calls.isEmpty) ready.add(id);
    missing[id] = calls.length;
    for (final target in calls) {
      (uses[target] ??= []).add(id);
    }
  }
  final result = <Declaration>{};
  while (ready.isNotEmpty) {
    final next = ready.removeLast();
    result.add(next);
    for (final caller in uses[next] ?? const <Declaration>[]) {
      if (stateful.contains(next)) stateful.add(caller);
      final left = missing[caller]! - 1;
      missing[caller] = left;
      if (left == 0) ready.add(caller);
    }
  }
  return (total: result, pure: result.difference(stateful));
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
  Map<int, IntLess> tests,
  int first,
  int second,
) {
  final firstIndex = body.parameters.indexOf(first);
  final secondIndex = body.parameters.indexOf(second);
  final blocks = {for (final block in body.blocks) block.id: block};
  var rises = true, falls = true;
  for (final order in const [-1, 0, 1]) {
    int? compare(int left, int right) {
      if (left == right) return 0;
      if (left == first && right == second) return order;
      if (left == second && right == first) return -order;
      return null;
    }

    final pending = [body.blocks.first.id], seen = <int>{};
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

/// Rewrites SSA inputs while preserving the operation and its effects.
MirOp mapMirInputs(MirOp op, int Function(int) value) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  StringLiteral() ||
  FunctionReference() ||
  ReadBinding() => op,
  WriteBinding(:final word, value: final id) => WriteBinding(word, value(id)),
  IntToString(value: final arg) => IntToString(value(arg)),
  IsNull(value: final arg) => IsNull(value(arg)),
  Invoke(:final function, :final arguments) => Invoke(
    value(function),
    arguments.map(value).toList(),
  ),
  IntAdd(:final left, :final right) => IntAdd(value(left), value(right)),
  IntSubtract(:final left, :final right) => IntSubtract(
    value(left),
    value(right),
  ),
  IntLess(:final left, :final right) => IntLess(value(left), value(right)),
  ListLength(:final list) => ListLength(value(list)),
  StaticCall(:final target, :final arguments) => StaticCall(
    target,
    arguments.map(value),
  ),
};

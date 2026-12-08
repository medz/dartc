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

/// Closed, acyclic calls containing only total integer operations. A missing
/// callee, unknown operation, back edge or recursive component prevents proof.
/// Starting at leaves makes every admitted call depend on an earlier proof.
Set<Declaration> returningIntegerFunctions(
  Iterable<MirFunction> functions, {
  required bool allowBindings,
}) {
  final uses = <Declaration, List<Declaration>>{};
  final missing = <Declaration, int>{}, ready = <Declaration>[];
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
              StaticCall() => true,
              ReadBinding() || WriteBinding() => allowBindings,
              _ => false,
            },
          ),
    )) {
      continue;
    }
    final calls = body.callees.toSet(), id = body.declaration;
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
      final left = missing[caller]! - 1;
      missing[caller] = left;
      if (left == 0) ready.add(caller);
    }
  }
  return result;
}

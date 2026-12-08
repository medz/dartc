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

/// Operations that do not throw locally in the integer slice.
bool isIntegerOperation(MirOp op) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  IntAdd() ||
  IntSubtract() ||
  IntLess() ||
  StaticCall() ||
  ReadBinding() ||
  WriteBinding() => true,
  _ => false,
};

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

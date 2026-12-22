part of '../mir.dart';

/// Functions and calls to them.
sealed class FunctionOp() extends MirOp {
  @override
  FunctionOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    FunctionReference() => this,
    Invoke o => Invoke(use(o.function), o.arguments.map(use)),
    StaticCall o => StaticCall(
      o.target,
      o.arguments.map(use),
      signature: o.signature,
    ),
  };

  @override
  Effects get effects => switch (this) {
    FunctionReference() => .none,
    StaticCall(:final signature) when signature.recordResult != 0 =>
      const Effects.call(result: .frame),
    Invoke() || StaticCall() => const Effects.call(),
  };

  @override
  List<Declaration> get callees => switch (this) {
    FunctionReference(:final target) || StaticCall(:final target) => [target],
    Invoke() => const [],
  };
}

final class FunctionReference(final Declaration target) extends FunctionOp;

/// Invokes a resolved function value with positional arguments.
final class Invoke(final ValueId function, Iterable<ValueId> arguments)
    extends FunctionOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// Calls a top-level function with positional arguments.
final class StaticCall(
  final Declaration target,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
}) extends FunctionOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

extension MirCalls on MirFunction {
  /// Record arguments whose fields a direct or indirect callee can read.
  Iterable<ValueId> get borrowedArguments sync* {
    for (final block in blocks) {
      for (final (_, op) in block.definitions) {
        switch (op) {
          case StaticCall(:final signature, :final arguments):
            for (final i in signature.recordParameters.keys) {
              yield arguments[i];
            }
          case Invoke(:final arguments):
            yield* arguments;
          default:
            break;
        }
      }
    }
  }

  Iterable<BindingWord> get bindingWords sync* {
    for (final block in blocks) {
      for (final (_, op) in block.definitions) {
        if (op case ReadBinding(:final word) || WriteBinding(:final word)) {
          yield word;
        }
      }
    }
  }

  /// A fresh set of the declarations this function calls or references.
  Set<Declaration> get callees => {
    for (final block in blocks)
      for (final (_, operation) in block.definitions) ...operation.callees,
  };
}

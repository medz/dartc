part of '../mir.dart';

/// Functions and calls to them.
sealed class FunctionOp() extends MirOp {
  @override
  FunctionOp _reading(ValueId Function(ValueId) use) => switch (this) {
    FunctionReference() ||
    CaughtObject() ||
    FrameRecord() ||
    FunctionNames() => this,
    SelectedFunction o => SelectedFunction(use(o.index), o.targets),
    Invoke o => Invoke(
      use(o.function),
      o.arguments.map(use),
      signature: o.signature,
    ),
    Activate o => Activate(o.target, o.arguments.map(use), o.classTag),
    Suspend o => Suspend(use(o.value), toOne: o.toOne),
    StaticCall o => StaticCall(
      o.target,
      o.arguments.map(use),
      signature: o.signature,
      writes: o.writes,
      classTag: o.classTag,
      fails: o.fails,
    ),
  };

  @override
  Object get form => switch (this) {
    FunctionReference(:final target) => (FunctionReference, target),
    SelectedFunction(:final targets) => (SelectedFunction, targets.join(' ')),
    CaughtObject() || FrameRecord() || FunctionNames() => runtimeType,
    Invoke(:final signature) => (Invoke, signature),
    StaticCall(:final target, :final signature) => (
      StaticCall,
      target,
      signature,
    ),
    Activate() || Suspend() => this,
  };

  @override
  Effects get effects => switch (this) {
    FunctionReference() ||
    SelectedFunction() ||
    FrameRecord() ||
    FunctionNames() => .none,
    CaughtObject() => const Effects(reads: [.variables]),
    StaticCall(:final signature) || Invoke(:final signature)
        when signature.returnsLanes =>
      const Effects.call(result: .frame),
    Invoke() || StaticCall() || Suspend() => const Effects.call(),
    Activate() => const .allocation([]),
  };

  @override
  List<Declaration> get callees => switch (this) {
    // What nothing catches is reported.
    StaticCall(target: throwObject) => const [throwObject, uncaughtObject],
    FunctionReference(:final target) ||
    StaticCall(:final target) ||
    Activate(:final target) => [target],
    SelectedFunction(:final targets) => targets,
    Invoke() ||
    CaughtObject() ||
    FrameRecord() ||
    FunctionNames() ||
    Suspend() => const [],
  };

  /// The functions that a value names from here on.
  List<Declaration> get named => switch (this) {
    FunctionReference() || SelectedFunction() || Activate() => callees,
    _ => const [],
  };
}

final class FunctionReference(final Declaration target) extends FunctionOp;

/// The address of the function at [index] among [targets].
final class SelectedFunction(final ValueId index, Iterable<Declaration> targets)
    extends FunctionOp {
  final List<Declaration> targets = .unmodifiable(targets);
}

/// The general value that led to the handler of a [Catch], before anything
/// else there runs.
final class CaughtObject() extends FunctionOp;

/// The address where the running function keeps that of its caller's record
/// and then the address it returns to. The function stays one of its own.
final class FrameRecord() extends FunctionOp;

/// The address of [functionNames].
final class FunctionNames() extends FunctionOp;

/// Invokes a resolved function value with positional arguments.
final class Invoke(
  final ValueId function,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
}) extends FunctionOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// A call of [target] that has not begun: an object of [classTag] whose
/// first field is the function that resumes it. That takes the object and a
/// reference, which is the last parameter of [target].
///
/// The body runs until it returns or comes to a [Suspend]. One that never
/// does can be resumed any number of times, each time from its start.
final class Activate(
  final Declaration target,
  Iterable<ValueId> arguments,
  final int classTag,
) extends FunctionOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

/// Returns [value] to whoever resumed this activation. The next one to do so
/// passes the reference that is the result here, where the body goes on. In a
/// body that suspends [toOne], everyone passes what the last parameter is.
final class Suspend(final ValueId value, {final bool toOne = false})
    extends FunctionOp;

/// All that a call can write that was there before: each field with the index
/// of the argument that has it, or null for any object, and [elements]. One
/// that [repeats] has no other effect either, and another call with the same
/// arguments gives the same result until something is written.
typedef CallWrites = ({Set<(int?, int)> fields, bool elements, bool repeats});

/// Calls a top-level function with positional arguments. It can write anything
/// unless [writes] tells more. If it returns, it gives an object of [classTag],
/// where that is known. One that [fails] never returns.
final class StaticCall(
  final Declaration target,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
  final CallWrites? writes,
  final int? classTag,
  final bool fails = false,
}) extends FunctionOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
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

  /// A fresh set of the declarations this function calls or references.
  Set<Declaration> get callees => {
    for (final block in blocks)
      for (final (_, operation) in block.definitions) ...operation.callees,
  };
}

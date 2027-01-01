part of '../mir.dart';

/// Functions and calls to them.
sealed class FunctionOp() extends MirOp {
  @override
  FunctionOp _reading(ValueId Function(ValueId) use) => switch (this) {
    FunctionReference() ||
    TableOp() ||
    CaughtObject() ||
    FrameRecord() ||
    FunctionNames() => this,
    SelectedFunction o => SelectedFunction(use(o.index), o.table),
    SelectedConstant o => SelectedConstant(use(o.index), o.table),
    Invoke o => Invoke(
      use(o.function),
      o.arguments.map(use),
      signature: o.signature,
      line: o.line,
    ),
    Activate o => Activate(o.target, o.arguments.map(use), o.classTag),
    Suspend o => Suspend(use(o.value), toOne: o.toOne, line: o.line),
    StaticCall o => o._withArguments(o.arguments.map(use), o.line),
  };

  @override
  Object get form => switch (this) {
    FunctionReference(:final target) => (FunctionReference, target),
    SelectedFunction(:final table) => (SelectedFunction, table),
    SelectedConstant(:final table) => (SelectedConstant, table),
    TableOp() => this,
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
    SelectedConstant() ||
    TableOp() ||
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
    SelectedFunction(:final table) || SelectedConstant(:final table) => [table],
    FunctionTable(:final targets) => targets,
    ConstantTable() ||
    Invoke() ||
    CaughtObject() ||
    FrameRecord() ||
    FunctionNames() ||
    Suspend() => const [],
  };

  /// The functions that a value names from here on.
  List<Declaration> get named => switch (this) {
    FunctionReference() ||
    SelectedFunction() ||
    SelectedConstant() ||
    TableOp() ||
    Activate() => callees,
    StaticCall() ||
    Invoke() ||
    CaughtObject() ||
    FrameRecord() ||
    FunctionNames() ||
    Suspend() => const [],
  };
}

final class FunctionReference(final Declaration target) extends FunctionOp;

/// A table with one of [targets] for each of [places], which ascend. No index
/// leads to a place between them, so others can use it.
///
/// A body of its own returns the table, and nothing calls that. However many
/// functions select from it, one body names what it has.
sealed class TableOp<T>(Iterable<int> places, Iterable<T> targets)
    extends FunctionOp {
  final List<int> places = .unmodifiableOf(places);
  final List<T> targets = .unmodifiableOf(targets);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TableOp<T> &&
          other.places.length == places.length &&
          places.indexed.every(
            (p) =>
                other.places[p.$1] == p.$2 &&
                other.targets[p.$1] == targets[p.$1],
          );

  @override
  int get hashCode => Object.hash(places.length, places.last, targets.last);

  /// The table that [body] returns, if it does only that.
  static TableOp<Object>? of(MirFunction body) =>
      switch (body.blocks.first.definitions) {
        [(_, final TableOp<Object> table)] => table,
        _ => null,
      };
}

/// A table of functions.
final class FunctionTable(super.places, super.targets)
    extends TableOp<Declaration>;

/// A table of constant objects, each by its symbol.
final class ConstantTable(super.places, super.targets) extends TableOp<String>;

/// The address of the function that the [FunctionTable] of [table] has at
/// [index].
final class SelectedFunction(final ValueId index, final Declaration table)
    extends FunctionOp;

/// The object that the [ConstantTable] of [table] has at [index].
final class SelectedConstant(final ValueId index, final Declaration table)
    extends FunctionOp;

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
  final SourceLine? line,
}) extends FunctionOp {
  final List<ValueId> arguments = lasting(arguments);

  /// The same call where [function] is always [target].
  StaticCall calling(Declaration target) =>
      StaticCall(target, arguments, signature: signature, line: line);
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
  final List<ValueId> arguments = lasting(arguments);
}

/// Returns [value] to whoever resumed this activation. The next one to do so
/// passes the reference that is the result here, where the body goes on. In a
/// body that suspends [toOne], everyone passes what the last parameter is.
final class Suspend(
  final ValueId value, {
  final bool toOne = false,

  /// Where it waits, for a stack trace of what it waits for.
  final SourceLine? line,
}) extends FunctionOp;

/// All that a call can write that was there before: each field with the index
/// of the argument that has it, or -1 for any object, and `elements`. One
/// that `repeats` has no other effect either, and another call with the same
/// arguments gives the same result until something is written. The fields it
/// `reads` are told in the same way, or not at all if it can throw, since what
/// catches that can read any.
typedef CallWrites = ({
  Set<(int, int)> fields,
  bool elements,
  bool repeats,
  Set<(int, int)>? reads,
});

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
  final SourceLine? line,
}) extends FunctionOp {
  final List<ValueId> arguments = lasting(arguments);

  StaticCall _withArguments(Iterable<ValueId> values, SourceLine? line) =>
      StaticCall(
        target,
        values,
        signature: signature,
        writes: writes,
        classTag: classTag,
        fails: fails,
        line: line,
      );
}

/// The lines of calls and of waits, which only a program that records traces
/// has.
extension CallLines on MirOp {
  SourceLine? get sourceLine => switch (this) {
    StaticCall(:final line) ||
    Invoke(:final line) ||
    Suspend(:final line) => line,
    _ => null,
  };

  /// This operation with [line], if it is a call or a wait.
  MirOp atLine(SourceLine? line) => switch (this) {
    StaticCall call => call._withArguments(call.arguments, line),
    Invoke call => Invoke(
      call.function,
      call.arguments,
      signature: call.signature,
      line: line,
    ),
    Suspend wait => Suspend(wait.value, toOne: wait.toOne, line: line),
    _ => this,
  };

  /// This operation, which also stands for one at [line] if that is noted.
  MirOp alsoAt(SourceLine? line) {
    if (line == null || !line.isNoted) return this;
    final own = sourceLine, all = own?.or(line) ?? line;
    return identical(all, own) ? this : atLine(all);
  }

  /// This operation, of the body of [callee], once that body takes the place
  /// of [call] and [use] gives its values.
  MirOp movedInto(
    Declaration callee,
    StaticCall call,
    ValueId Function(ValueId) use,
  ) {
    final moved = withInputs(use);
    if (moved is! StaticCall && moved is! Invoke) return moved;
    final own = moved.sourceLine, around = call.line;
    if (own == null && around == null) return moved;
    return moved.atLine((own ?? const SourceLine(0)).movedInto(callee, around));
  }
}

/// Where [b] calls what never returns, if it does.
int? failureIn(BasicBlock<MirOp> b) {
  if (!b.has(.call)) return null;
  final at = b.definitions.indexWhere(
    (d) => switch (d.$2) {
      StaticCall(:final target, :final fails) =>
        (fails || endings.contains(target)) && !b.catches(d.$1),
      _ => false,
    },
  );
  return at < 0 ? null : at;
}

extension MirCalls on MirFunction {
  /// Whether it names functions only to call them.
  bool get onlyCalls =>
      !has(.selection) && !has(.activation) && !has(.reference);

  Iterable<BindingWord> get bindingWords sync* {
    for (final block in blocks) {
      if (!block.has(.binding)) continue;
      for (final (_, op) in block.definitions) {
        if (op case ReadBinding(:final word) || WriteBinding(:final word)) {
          yield word;
        }
      }
    }
  }
}

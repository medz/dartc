/// Operations on the values of Dart, before anything decides how a machine holds
/// them.
library;

import 'dart:typed_data';

import 'ssa.dart';

export 'ssa.dart'
    show
        InstanceEdges,
        WeakFields,
        consoleLine,
        commandError,
        accountExternal,
        registerResource;

part 'src/call.dart';
part 'src/cells.dart';
part 'src/foreign.dart';
part 'src/general.dart';
part 'src/headers.dart';
part 'src/instance.dart';
part 'src/lanes.dart';
part 'src/packed.dart';
part 'src/scalar.dart';
part 'src/spans.dart';
part 'src/references.dart';
part 'src/storage.dart';
part 'src/text.dart';
part 'src/writer.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

/// Each family answers for its operations in its own file.
sealed class MirOp() implements Operation {
  /// The same operation on other values, or itself where they are its own.
  MirOp withInputs(ValueId Function(ValueId) use) {
    final own = inputs, read = mapValues(own, use);
    return identical(read, own) && !_isItsForm ? this : _on(read);
  }

  /// The same operation on [values], one for each that this one reads.
  MirOp _on(List<ValueId> values) {
    // A call has its operands as its arguments, in the same order.
    if (this case StaticCall call) {
      return call._withArguments(values, call.line);
    }
    var next = 0;
    return _reading((_) => values[next++]).._inputs = values;
  }

  /// The same operation on other values. It asks for each value it reads
  /// once, in order.
  MirOp _reading(ValueId Function(ValueId) use);

  @override
  List<ValueId> get inputs => switch (this) {
    StaticCall(:final arguments) => arguments,
    _ => _inputs ??= _findInputs(),
  };

  List<ValueId> _findInputs() {
    final read = <ValueId>[];
    _reading((value) {
      read.add(value);
      return value;
    });
    return lasting(read);
  }

  List<ValueId>? _inputs;

  /// What it does with its operands. Two operations with equal forms take as
  /// many operands, and do the same with the same ones. One that does not tell
  /// equals only itself.
  Object get form => this;

  /// Whether nothing but itself equals it, so that a copy is another one.
  bool get _isItsForm => switch (this) {
    Activate() ||
    Suspend() ||
    NewChain() ||
    IntegerText() ||
    ForeignOp() => true,
    _ => false,
  };

  @override
  List<Declaration> get callees => const [];

  @override
  Trait? get trait => switch (this) {
    StaticCall() => .call,
    Invoke() => .invocation,
    SelectedFunction() => .selection,
    Activate() => .activation,
    Suspend() => .suspension,
    FunctionReference() ||
    SelectedConstant() ||
    TableOp() ||
    WriteString() => .reference,
    FrameRecord() => .frame,
    NewInstance() => .object,
    NewChain() => .chain,
    NewByteList() => .bytes,
    NewArray() ||
    GrowArray() ||
    JoinStrings() ||
    ToGeneral(boxTag: _?) => .allocation,
    ForeignCall() => .foreign,
    CopySpan() => .copy,
    ClassTag() || ValueTag() => .classTag,
    CellOp() when this is ReadBinding || this is WriteBinding => .binding,
    Uncaught() => .uncaught,
    _ => null,
  };
}

extension MirReading on BasicBlock<MirOp> {
  /// This block with what [use] gives for each value that it reads.
  BasicBlock<MirOp> reading(ValueId Function(ValueId) use) {
    final read = replacing((_, op) => op.withInputs(use));
    final next = mapTransfer(end, use);
    return identical(next, end) ? read : read.changed(end: next);
  }
}

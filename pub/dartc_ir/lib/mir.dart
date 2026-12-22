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
part 'src/instance.dart';
part 'src/scalar.dart';
part 'src/spans.dart';
part 'src/references.dart';
part 'src/storage.dart';
part 'src/text.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

/// Each family answers for its operations in its own file.
sealed class MirOp() implements Operation {
  /// The same operation on other values, or itself where they are its own.
  MirOp withInputs(ValueId Function(ValueId) use) {
    final own = inputs, read = [for (final value in own) use(value)];
    if (!_isItsForm && sameValues(read, own)) return this;
    var next = 0;
    return _reading((_) => read[next++]).._inputs = read;
  }

  /// The same operation on other values. It asks for each value it reads
  /// once, in order.
  MirOp _reading(ValueId Function(ValueId) use);

  @override
  List<ValueId> get inputs => _inputs ??= () {
    final read = <ValueId>[];
    _reading((value) {
      read.add(value);
      return value;
    });
    return read;
  }();
  List<ValueId>? _inputs;

  /// What it does with its operands. Two operations with equal forms do the
  /// same with the same operands. One that does not tell equals only itself.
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

  /// The functions it names.
  List<Declaration> get callees => const [];
}

extension MirReading on BasicBlock<MirOp> {
  /// This block with what [use] gives for each value that it reads.
  BasicBlock<MirOp> reading(ValueId Function(ValueId) use) {
    List<(ValueId, MirOp)>? read;
    for (final (i, (id, op)) in definitions.indexed) {
      final next = op.withInputs(use);
      if (read == null && identical(next, op)) continue;
      (read ??= definitions.sublist(0, i)).add((id, next));
    }
    return changed(definitions: read, end: mapTransfer(end, use));
  }
}

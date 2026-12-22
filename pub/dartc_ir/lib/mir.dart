import 'ssa.dart';

export 'ssa.dart'
    show
        InstanceEdges,
        WeakFields,
        propertyEntry,
        readProperty,
        updateProperty,
        propertyRead,
        propertyUpdate,
        consoleLine,
        parseArgument,
        commandError,
        eventOwner,
        eventEntry,
        detachEvents,
        resourceEntry,
        resourceFields,
        registerResource,
        settleResources,
        accountExternal,
        nativeAllocate,
        nativeFree;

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
  /// The same operation on other values. It asks for each value it reads
  /// once, in order.
  MirOp withInputs(ValueId Function(ValueId) use);

  @override
  late final List<ValueId> inputs = () {
    final read = <ValueId>[];
    withInputs((value) {
      read.add(value);
      return value;
    });
    return read;
  }();

  /// The functions it names.
  List<Declaration> get callees => const [];
}

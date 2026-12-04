import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'boxes.dart';
import 'dispatch.dart';
import 'statics.dart';

/// Lowers calls of the runtime functions that test objects against types, and
/// throw unless they are of them.
///
/// Type arguments are often types that no class is of but their own, such as
/// `int`. For these, the class of the object tells: the object is of such a
/// type if its class passes the test of the type. Everything else, and null,
/// is left to the call.
final class InstanceTests(
  final ObjectLayout _layout,
  final StaticData _statics,
  final BoxLowering _boxes,

  /// Adds blocks to the function.
  final void Function(LirBlock block) _addBlock,
) {
  HirModule get _module => _layout.module;

  /// Whether a call of [target] with [type] is lowered here.
  bool lowers(HirCallable target, HirValue type) =>
      (target == _module.isInstance || target == _module.castTo) &&
      switch (type) {
        HirStatic(:final object) => _module.sealedTypes.containsKey(object),
        HirNew() => false,
        _ => _module.sealedTypes.isNotEmpty,
      };

  /// Whether [object] is of [type], which [lowers] allowed, where [call] asks
  /// the runtime. Ends [block], and returns the block that continues and the
  /// answer, or [call] if it throws instead and gives nothing. Null passes
  /// without the call if [nullPasses].
  (LirBlock, LirValue) lower(
    LirBlock block,
    LirValue object,
    HirValue type,
    LirValue typeObject,
    LirCall call, {
    required bool answers,
    bool nullPasses = false,
  }) {
    final asked = _newBlock(), yes = _newBlock(), present = _newBlock();
    final done = _newBlock([if (answers) .i64]);
    final isNull = block.add(Compare(.eq, object, block.add(ConstNull())));
    block.end(
      Branch(isNull, LirEdge(nullPasses ? yes : asked), LirEdge(present)),
    );
    final (next, number) = _boxes.classNumber(
      present,
      object,
      mayBeInteger: true,
    );
    final LirValue passes;
    if (type case HirStatic(object: final known)) {
      final test = _statics.test(_module.sealedTypes[known]!);
      passes = test.check(next, number);
    } else {
      // The type that the class decides, if any, at its number.
      final table = next.add(StaticObject(_statics.sealedTypes));
      final offset = next.add(IntBinary(.shl, number, next.add(ConstInt(3))));
      final decided = next.add(Load(.ref, table, offset: 8, index: offset));
      passes = next.add(Compare(.eq, decided, typeObject));
    }
    next.end(Branch(passes, LirEdge(yes), LirEdge(asked)));
    if (!answers) {
      yes.end(Jump(LirEdge(done)));
      asked.add(call);
      asked.end(Jump(LirEdge(done)));
      return (done, call);
    }
    yes.end(Jump(LirEdge(done, [yes.add(ConstInt(1))])));
    asked.end(Jump(LirEdge(done, [asked.add(call)])));
    return (done, done.parameters.single);
  }

  LirBlock _newBlock([List<LirType> parameters = const []]) {
    final block = LirBlock(parameters);
    _addBlock(block);
    return block;
  }
}

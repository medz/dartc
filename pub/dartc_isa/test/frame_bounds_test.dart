import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_object/dartc_object.dart' show Safepoint;
import 'package:test/test.dart';

void main() {
  test(
    'a frame orders physical spill distances and preserved bank indices',
    () {
      final points = <Safepoint>[];
      final frame = ManagedFrame(
        points,
        [19, 20, 21],
        {1: 16},
        (i) => 96 - 8 * i,
      );
      frame.safepoint(36, [
        .inSlot(1),
        .inRegister(21),
        .inSlot(0),
        .inRegister(19),
        .inSlot(5),
      ]);
      final point = points.single;
      expect(point.offset, 36);
      expect(point.slots, [56, 88, 96]);
      expect(point.registers, [0, 2]);
      expect(point.saved, {1: 16});
    },
  );

  test('a nested call extends a frame, consecutive calls share space', () {
    const run = (library: 'example', name: 'run');
    const invoke = (library: 'example', name: 'invoke');
    final helper = WordBuilder(invoke), caller = WordBuilder(run);
    final child = helper.block(1), root = caller.block(1);
    child.end = Return(child.add(CallAddress(child.parameters.single, [])));
    root.add(CallDirect(invoke, root.parameters));
    root.end = Return(root.add(CallAddress(root.parameters.single, [])));
    final a = caller.finish(), b = helper.finish();
    const callback = 48;
    final nested = integerFrameBound(b) + callback;
    final depths = callFrameBounds([a, b], indirectBytes: callback);
    expect(depths[invoke], nested);
    expect(depths[run], integerFrameBound(a) + nested);
  });
}

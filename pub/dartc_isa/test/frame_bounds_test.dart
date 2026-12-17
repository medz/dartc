import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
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
        {20: 16},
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
    const address = ValueId(0), result = ValueId(1);
    LirFunction fn(Declaration name, List<(ValueId, WordOp)> prefix) =>
        LirFunction(name, [
          BasicBlock(
            const BlockId(0),
            [address],
            [...prefix, (result, CallAddress(address, []))],
            Return(result),
          ),
        ]);
    final a = fn(run, [
      (const ValueId(2), CallDirect(invoke, [address])),
    ]);
    final b = fn(invoke, const []);
    const callback = 48;
    final nested = integerFrameBound(b) + callback;
    final depths = callFrameBounds([a, b], indirectBytes: callback);
    expect(depths[invoke], nested);
    expect(depths[run], integerFrameBound(a) + nested);
  });
}

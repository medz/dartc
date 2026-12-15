import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:test/test.dart';

void main() {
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

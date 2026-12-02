import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

void main() {
  test('dispatch retains every receiver admitted by a reachable call', () {
    for (final unbounded in [false, true]) {
      final classes = [
        for (final name in ['A', 'B', 'C', 'D']) HirClass(name, null, []),
      ];
      final array = HirClass('Array', null, [], .references);
      final roots = HirGlobal(
        'receivers',
        .reference,
        HirConstObject(array, {}, [
          for (final target in classes) HirConstObject(target, {}),
        ]),
      );
      final first = HirTypeTest('A or B'), second = HirTypeTest('B or C');
      final selector = HirSelector('index', [], .integer);
      final methods = <HirClass, HirFunction>{};
      for (final (i, target) in classes.indexed) {
        final block = HirBlock([.reference]);
        block.end(HirReturn(block.add(HirConst(i))));
        methods[target] = HirFunction('${target.name}.index', [
          .reference,
        ], .integer)..define([block]);
      }
      final block = HirBlock(), values = block.add(HirLoadGlobal(roots));
      HirValue at(int index) => block.add(
        HirLoadElement(.reference, values, block.add(HirConst(index))),
      );
      block.add(HirVirtualCall(selector, at(0), [], bound: first));
      final last = block.add(
        HirVirtualCall(selector, at(2), [], bound: unbounded ? null : second),
      );
      block.end(HirExit(last));
      final main = HirFunction('main', [])..define([block]);
      final module = HirModule(
        main,
        [main, ...methods.values],
        classes: [classes.first, array, ...classes.skip(1)],
        globals: [roots],
        dispatch: {selector: methods},
        likely: {selector: classes},
        tests: {
          first: {classes[0], classes[1]},
          second: {classes[1], classes[2]},
        },
      );
      final result = optimizeProgram(module, enabled: {.decideTypes});
      verifyHir(result);
      expect(HirInterpreter(result).run(), 2);
      final expected = unbounded ? classes : classes.take(3);
      expect(result.dispatch[selector]!.keys, orderedEquals(expected));
      expect(result.likely[selector], orderedEquals(expected));
      final numbers = expected.map(result.classes.indexOf).toList()..sort();
      expect(numbers.last - numbers.first + 1, expected.length);
      expect(
        result.functions,
        orderedEquals([main, for (final c in expected) methods[c]]),
      );
    }
  });
}

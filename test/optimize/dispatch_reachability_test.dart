import 'dart:math';

import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

/// A virtual call constructs the next object in a ring, including allocations
/// whose exceptions are handled.
HirFunction _next(HirClass from, HirClass to, bool catches) {
  final start = HirBlock([.reference]), blocks = [start];
  final allocation = HirNew(to);
  if (catches) {
    final done = HirBlock([.reference]),
        failed = HirBlock([.reference, .reference]);
    start.end(HirInvoke(allocation, HirEdge(done), HirEdge(failed)));
    done.end(HirReturn(done.parameters.single));
    failed.end(HirThrow(failed.parameters.first, failed.parameters.last));
    blocks.addAll([done, failed]);
  } else {
    start.end(HirReturn(start.add(allocation)));
  }
  return HirFunction('${from.name}.next', [.reference], .reference)
    ..define(blocks);
}

void main() {
  test('only a rooted ring of receiving classes reaches its methods', () {
    final random = Random(106);
    for (final count in [1, 2, 5, 8]) {
      final classes = List.generate(9, (i) => HirClass('C$i', null, []));
      final shuffled = [...classes]..shuffle(random);
      final live = shuffled.take(count).toList(),
          dead = shuffled.skip(count).toList();
      final next = HirSelector('next', [], .reference),
          number = HirSelector('number', [], .integer);
      final makers = <HirClass, HirFunction>{},
          numbers = <HirClass, HirFunction>{};
      for (final ring in [live, dead]) {
        for (final (i, target) in ring.indexed) {
          makers[target] = _next(target, ring[(i + 1) % ring.length], i.isEven);
          final block = HirBlock([.reference]);
          block.end(HirReturn(block.add(HirConst(classes.indexOf(target)))));
          numbers[target] = HirFunction('${target.name}.number', [
            .reference,
          ], .integer)..define([block]);
        }
      }
      final array = HirClass('Roots', null, [], .references);
      final contents = HirConstObject(array, {}, [
        HirConstObject(live.first, {}),
      ]);
      final global = HirGlobal('root', .reference, contents),
          start = HirBlock();
      final object = start.add(
        HirLoadElement(
          .reference,
          start.add(HirLoadGlobal(global)),
          start.add(HirConst(0)),
        ),
      );
      final made = start.add(HirVirtualCall(next, object, []));
      start.end(HirExit(start.add(HirVirtualCall(number, made, []))));
      final main = HirFunction('main', [])..define([start]);
      final module = HirModule(
        main,
        [main, ...makers.values, ...numbers.values],
        classes: [array, ...classes],
        globals: [global],
        dispatch: {next: makers, number: numbers},
        likely: {next: shuffled, number: shuffled},
      );
      final expected = classes.indexOf(live[1 % count]);
      expect(HirInterpreter(module).run(), expected);
      final result = optimizeProgram(module, enabled: {.decideTypes});
      verifyHir(result);
      expect(HirInterpreter(result).run(), expected);
      for (final selector in [next, number]) {
        expect(result.dispatch[selector]!.keys, unorderedEquals(live));
        expect(result.likely[selector], live);
      }
      expect(result.functions, hasLength(1 + count * 2));
    }
  });
}

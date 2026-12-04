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
  test('virtual calls use classes stored through other functions', () {
    final item = HirField('item', .reference, hasKnownStores: true);
    final box = HirClass('Box', null, [item]);
    final first = HirClass('First', null, []);
    final second = HirClass('Second', null, []);
    final selector = HirSelector('value', [], .integer);
    final one = _returnsNumber(first, 1), two = _returnsNumber(second, 2);

    final store = HirBlock([.reference, .reference]);
    store.add(HirStore(item, store.parameters.first, store.parameters.last));
    store.end(HirReturn());
    final save = HirFunction('save', [.reference, .reference])..define([store]);

    final start = HirBlock();
    final holder = start.add(HirNew(box));
    final value = start.add(HirStatic(HirConstObject(first, {})));
    start.add(HirCall(save, [holder, value]));
    final loaded = start.add(HirLoad(item, holder));
    final offset = start.add(HirConst(6));
    final place = HirPlace(
      'value',
      'example.dart',
      2,
      HirPlace('main', 'example.dart', 5),
    );
    final resultBlock = HirBlock([.integer, .integer]);
    final handler = HirBlock([.reference, .reference, .integer]);
    start.end(
      HirInvoke(
        HirVirtualCall(selector, loaded, [])..place = place,
        HirEdge(resultBlock, [offset]),
        HirEdge(handler, [offset]),
      ),
    );
    resultBlock.end(
      HirExit(
        resultBlock.add(
          HirIntBinary(
            .add,
            resultBlock.parameters.first,
            resultBlock.parameters.last,
          ),
        ),
      ),
    );
    handler.end(HirExit(handler.parameters.last));
    final main = HirFunction('main', [])..define([start, resultBlock, handler]);
    final module = HirModule(
      main,
      [main, save, one, two],
      classes: [box, first, second],
      globals: [HirGlobal('other', .reference, HirConstObject(second, {}))],
      dispatch: {
        selector: {first: one, second: two},
      },
    );

    expect(HirInterpreter(module).run(), 7);
    final result = optimizeProgram(module, enabled: {.devirtualize});
    verifyHir(result);
    expect(HirInterpreter(result).run(), 7);
    expect(result.dispatch, isEmpty);
    expect(result.functions, isNot(contains(two)));
    final invoke = main.entry.terminator! as HirInvoke;
    expect((invoke.call as HirCall).target, one);
    expect(invoke.call.place, same(place));
    expect(invoke.implicit(invoke.onReturn), [HirType.integer]);
    expect(invoke.implicit(invoke.onThrow), [
      HirType.reference,
      HirType.reference,
    ]);
  });

  test('calls that only fields tell inline only bodies without calls', () {
    final item = HirField('item', .reference, hasKnownStores: true);
    final box = HirClass('Box', null, [item]);
    final first = HirClass('First', null, []);
    final second = HirClass('Second', null, []);
    final value = HirSelector('value', [], .integer);
    final twice = HirSelector('twice', [], .integer);
    final one = _returnsNumber(first, 1), two = _returnsNumber(second, 2);
    final constant = HirBlock();
    constant.end(HirReturn(constant.add(HirConst(3))));
    final three = HirFunction('three', [], .integer, true, null, true)
      ..define([constant]);
    final calling = HirBlock([.reference]);
    calling.end(HirReturn(calling.add(HirCall(three, []))));
    final firstTwice = HirFunction('First.twice', [.reference], .integer)
      ..define([calling]);

    final store = HirBlock([.reference, .reference]);
    store.add(HirStore(item, store.parameters.first, store.parameters.last));
    store.end(HirReturn());
    final save = HirFunction(
      'save',
      [.reference, .reference],
      null,
      true,
      null,
      true,
    )..define([store]);

    final start = HirBlock();
    final holder = start.add(HirNew(box));
    final made = start.add(HirStatic(HirConstObject(first, {})));
    start.add(HirCall(save, [holder, made]));
    final loaded = start.add(HirLoad(item, holder));
    final sum = start.add(
      HirIntBinary(
        .add,
        start.add(HirVirtualCall(value, loaded, [])),
        start.add(HirVirtualCall(twice, loaded, [])),
      ),
    );
    start.end(HirExit(sum));
    final main = HirFunction('main', [])..define([start]);
    final module = HirModule(
      main,
      [main, save, one, two, three, firstTwice],
      classes: [box, first, second],
      globals: [HirGlobal('other', .reference, HirConstObject(second, {}))],
      dispatch: {
        value: {first: one, second: two},
        twice: {first: firstTwice, second: two},
      },
    );

    expect(HirInterpreter(module).run(), 4);
    final result = optimizeProgram(module, enabled: {.devirtualize, .inline});
    verifyHir(result);
    expect(HirInterpreter(result).run(), 4);
    final called = {
      for (final block in result.main.blocks)
        for (final instruction in block.instructions)
          if (instruction case HirCall(:final HirFunction target)) target,
    };
    expect(called, contains(firstTwice));
    expect(called, isNot(contains(one)));
  });

  test('virtual calls use classes that globals hold', () {
    final first = HirClass('First', null, []);
    final second = HirClass('Second', null, []);
    final selector = HirSelector('value', [], .integer);
    final one = _returnsNumber(first, 1), two = _returnsNumber(second, 2);
    final global = HirGlobal('current', .reference, HirConstObject(first, {}));

    final store = HirBlock();
    store.add(
      HirStoreGlobal(global, store.add(HirStatic(HirConstObject(first, {})))),
    );
    store.end(HirReturn());
    final reset = HirFunction('reset', [])..define([store]);

    final start = HirBlock();
    start.add(HirCall(reset, []));
    final loaded = start.add(HirLoadGlobal(global));
    start.end(HirExit(start.add(HirVirtualCall(selector, loaded, []))));
    final main = HirFunction('main', [])..define([start]);
    final module = HirModule(
      main,
      [main, reset, one, two],
      classes: [first, second],
      globals: [
        global,
        HirGlobal('other', .reference, HirConstObject(second, {})),
      ],
      dispatch: {
        selector: {first: one, second: two},
      },
    );

    expect(HirInterpreter(module).run(), 1);
    final result = optimizeProgram(module, enabled: {.devirtualize});
    verifyHir(result);
    expect(HirInterpreter(result).run(), 1);
    expect(result.dispatch, isEmpty);
    expect(result.functions, isNot(contains(two)));
  });

  test('a runtime entry can receive an object from outside the program', () {
    final first = HirClass('First', null, []);
    final second = HirClass('Second', null, []);
    final one = _returnsNumber(first, 1), two = _returnsNumber(second, 2);
    final selector = HirSelector('value', [], .integer);
    final body = HirBlock([.reference, .reference]);
    body.end(
      HirReturn(body.add(HirVirtualCall(selector, body.parameters.first, []))),
    );
    final external = HirFunction('external', [.reference, .reference], .integer)
      ..define([body]);
    final start = HirBlock();
    final argument = start.add(HirStatic(HirConstObject(first, {})));
    start.end(HirExit(start.add(HirCall(external, [argument, argument]))));
    final main = HirFunction('main', [])..define([start]);
    final result = optimizeProgram(
      HirModule(
        main,
        [main, external, one, two],
        classes: [first, second],
        globals: [HirGlobal('other', .reference, HirConstObject(second, {}))],
        uncaught: external,
        dispatch: {
          selector: {first: one, second: two},
        },
      ),
      enabled: {.devirtualize},
    );
    verifyHir(result);
    expect(result.dispatch[selector], {first: one, second: two});
  });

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

HirFunction _returnsNumber(HirClass owner, int value) {
  final block = HirBlock([.reference]);
  block.end(HirReturn(block.add(HirConst(value))));
  return HirFunction('${owner.name}.value', [.reference], .integer)
    ..define([block]);
}

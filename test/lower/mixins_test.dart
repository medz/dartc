import 'dart:math';

import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/src/lower/dispatch.dart';
import 'package:dartc_compiler/src/lower/mixins.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

void main() {
  test('two applications dispatch to one emitted member', () async {
    final module = await translate('''
mixin M { int add(int x) => x + 1; }
class A with M {}
class B with M {}
void main() { for (final m in <M>[A(), B()]) print(m.add(1)); }
''');
    final members = module.functions.where((f) => f.name == 'M.add');
    expect(members, hasLength(2));
    final names = functionSymbols(module);
    final name = members.map((f) => names[f]!).toSet().single;
    final lowered = lowerProgram(module);
    expect(
      lowered.functions.where((f) => f.name.endsWith('.M.add')).single.name,
      name,
    );
    final table = lowered.tables.singleWhere((t) => t.name == dispatchSymbol);
    expect(table.functions.where((target) => target == name), hasLength(2));
  });

  test('dispatch adapters share only when their mixin targets agree', () async {
    final module = await translate('''
class Base { int value() => 3; }
class Other extends Base { @override int value() => 7; }
mixin M on Base { int add([int x = 1]) => super.value() + x; }
class A extends Base with M {}
class B extends Base with M {}
class C extends Other with M {}
void main() { for (final m in <M>[A(), B(), C()]) print(m.add()); }
''');
    final names = functionSymbols(module);
    final entries = module.dispatch.values.singleWhere(
      (row) => row.values.any((target) => target.name == 'adapt M.add'),
    );
    String body(String receiver) {
      final class_ = entries.keys.singleWhere((c) => c.name == receiver);
      return names[entries[class_]]!;
    }

    expect(body('B'), body('A'));
    expect(body('C'), isNot(body('A')));
  });

  test(
    'recursive applications share exactly when every field slot agrees',
    _recursiveApplications,
  );
}

void _recursiveApplications() {
  final random = Random(104);
  for (var trial = 0; trial < 32; trial++) {
    final count = 1 + random.nextInt(8), layers = 3 + random.nextInt(5);
    final members = List.generate(count, (_) => Object());
    final classes = <HirClass>[], offsets = <List<int>>[];
    final methods = <List<HirFunction>>[];
    for (var layer = 0; layer < layers; layer++) {
      // At least two identical layers and one mismatch at a single member.
      final slots = List.generate(
        count,
        (_) => layer < 3 ? 0 : random.nextInt(3),
      );
      if (layer == 2) slots.last = 1;
      offsets.add(slots);
      final row = [
        for (var i = 0; i < count; i++)
          HirFunction('M.f$i', [.reference], .integer, true, members[i]),
      ];
      methods.add(row);
      final fields = List.generate(3, (j) => HirField('f$j', .integer));
      classes.add(HirClass('L$layer', null, fields));
      for (var i = 0; i < count; i++) {
        final field = fields[slots[i]];
        final head = HirBlock([.reference]),
            base = HirBlock(),
            step = HirBlock();
        final self = head.parameters.single;
        final value = head.add(HirLoad(field, self));
        final zero = head.add(HirConst(0));
        final done = head.add(HirCompare(.equal, value, zero));
        head.end(HirBranch(done, HirEdge(base), HirEdge(step)));
        base.end(HirReturn(value));
        step.end(HirReturn(step.add(HirCall(row[(i + 1) % count], [self]))));
        row[i].define([head, base, step]);
      }
    }
    final main = HirFunction('main', [])
      ..define([HirBlock()..end(HirReturn())]);
    final module = HirModule(main, [
      main,
      ...methods.expand((row) => row),
    ], classes: classes);
    final shared = sharedMixinBodies(module, ObjectLayout(module));
    for (var layer = 0; layer < layers; layer++) {
      for (var other = 0; other < layer; other++) {
        final same = offsets[layer].indexed.every(
          (slot) => slot.$2 == offsets[other][slot.$1],
        );
        for (var i = 0; i < count; i++) {
          final a = methods[layer][i], b = methods[other][i];
          expect(
            identical(shared[a] ?? a, shared[b] ?? b),
            same,
            reason:
                'trial $trial, member $i, slots ${offsets[layer]} vs ${offsets[other]}',
          );
        }
      }
    }
  }
}

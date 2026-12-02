import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/programs.dart';

void main() {
  programs('dynamic');

  test('inherited members share their dynamic call entries', () async {
    final module = await translate('''
      class Box<T> {
        T? value;
        T pick(T input) => input;
      }
      class A extends Box<int> {}
      class B extends Box<String> {}
      class C extends A {
        @override
        int pick(int input) => 2;
      }
      void main() {
        for (final dynamic box in [A(), B(), C()]) {
          box.value = null;
          print(box.value);
          print(box.pick(1));
        }
      }
    ''');
    for (final name in [
      'dynamic call pick 1',
      'dynamic get value 0',
      'dynamic set value 1',
    ]) {
      final table = module.dispatch.entries.singleWhere(
        (e) => e.key.name == name,
      );
      final entries = {
        for (final e in table.value.entries) e.key.name: e.value,
      };
      expect(entries['A'], isNotNull);
      expect(entries['B'], same(entries['A']));
      expect(
        entries['C'],
        name == 'dynamic call pick 1'
            ? isNot(same(entries['A']))
            : same(entries['A']),
      );
    }
  });

  test('what has no member is told by one function for all classes', () async {
    final module = await translate('''
      class A {}
      class B {}
      class C { void foo(int a, int b) {} }
      class D { void foo(String a, int b) {} }
      class E extends C {}
      void main() {
        for (final dynamic d in [A(), B(), C(), D(), E(), null, () {}]) {
          d.foo(1);
          d.foo;
          d.foo = 1;
          d.bar();
        }
      }
    ''');
    int count(String name) =>
        module.functions.where((f) => f.name == name).length;
    // A call tells whether there is no foo, or what it takes.
    expect(count('no foo'), 3 + 2);
    expect(count('no bar'), 1);
  });
}

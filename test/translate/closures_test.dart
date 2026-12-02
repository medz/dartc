import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/programs.dart';

void main() {
  programs('closures');

  test('functions with the same metadata answer share an entry', () async {
    final module = await translate('''
      void first() {}
      void second() {}
      bool equal(Function a, Function b) => a == b;
      void main() {
        if (equal(first, second)) throw 1;
      }
    ''');
    for (final name in ['receiverOf', 'typesOf']) {
      final row = module.dispatch.entries.singleWhere(
        (e) => e.key.name == name,
      );
      final first = row.value.entries.singleWhere((e) => e.key.name == 'first');
      final second = row.value.entries.singleWhere(
        (e) => e.key.name == 'second',
      );
      expect(first.value, same(second.value));
    }
  });
}

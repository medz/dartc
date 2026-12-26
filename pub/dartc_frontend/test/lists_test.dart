import 'package:dartc_ir/mir.dart';
import 'package:test/test.dart';

import 'support/build.dart';

/// How many calls of `made` in a list literal with [length] of them come before
/// the list has its room.
Future<int> _callsBeforeRoom(int length) async {
  final calls = [for (var i = 0; i < length; i++) 'made($i)'].join(', ');
  final (:library, facts: _, :functions) = await build('''
Object made(int value) => value > 3 ? '\$value' : value;
List<Object> all() => [$calls];
void main() => print(all());
''');
  final all = functions.singleWhere(
    (f) => f.declaration.library == library && f.declaration.name == 'all',
  );
  final operations = [
    for (final block in all.blocks)
      for (final (_, operation) in block.definitions) operation,
  ];
  return operations
      .takeWhile((operation) => operation is! NewArray)
      .whereType<StaticCall>()
      .length;
}

void main() {
  test('a long list keeps few of its values in the frame', () async {
    expect(await _callsBeforeRoom(60), 60);
    expect(await _callsBeforeRoom(300), 65);
  });
}

@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// They are here and not in files, as other tools can not read them yet.
const _sources = {
  'main.dart': '''
import 'dart:convert' as tools;

part 'first.dart';

Future<void> main() async {
  print(tools.jsonEncode([1]));
  first();
  await second();
}
''',
  'first.dart': '''
part of 'main.dart';

import 'dart:math';
import 'dart:math' as tools;

part 'inner/second.dart';

void first() {
  print(max(1, 2));
  // One prefix for the imports of both sources.
  print(tools.jsonEncode({'least': tools.min(1, 2)}));
}
''',
  'inner/second.dart': r'''
part of '../first.dart';

import 'names.dart' show max, Twice;
import 'names.dart' deferred as tools show least;

Future<void> second() async {
  print(max(1, 2));
  print(min(3, 4).twice);
  try {
    tools.least();
  } catch (error) {
    print('not loaded');
  }
  await tools.loadLibrary();
  print(tools.least());
}
''',
  'inner/names.dart': r'''
String max(int a, int b) => 'the larger one of $a and $b';
String least() => 'loaded';

extension Twice on int {
  int get twice => this * 2;
}
''',
};

/// A part has imports of its own. Those of the source around it hold in it too,
/// where its own have no such name.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/future-releases/parts-with-imports/feature-specification.md#L207-L306)
void main() => test('parts have imports and parts of their own', () async {
  final directory = Directory.systemTemp.createTempSync('parts');
  addTearDown(() => directory.deleteSync(recursive: true));
  for (final MapEntry(key: path, value: source) in _sources.entries) {
    File('${directory.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(source);
  }
  final executable = await build('${directory.path}/main.dart');
  await expectRuns(
    executable,
    output:
        '[1]\n2\n{"least":1}\nthe larger one of 1 and 2\n6\nnot loaded\n'
        'loaded\n',
  );
});

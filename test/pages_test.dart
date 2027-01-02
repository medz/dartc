@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// What a program may not do with the pages that it has.
const _ends = {
  'beyond': 'pages.start[3 * size] = 1;',
  'closed': 'pages.protect(0, size, .none); print(pages.start.value);',
  'written': 'pages.protect(0, size, .read); pages.start.value = 1;',
  'discarded': 'pages.discard(0, size); print(pages.start.value);',
  'again': 'pages.discard(0, size, .read); pages.start.value = 1;',
};

void main() {
  test('pages end a program that does what it may not', () async {
    final work = Directory.systemTemp.createTempSync('dartc-pages-');
    addTearDown(() => work.deleteSync(recursive: true));
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

void main(List<String> arguments) {
  final size = Pages.size, pages = Pages.open(4 * size);
  pages.protect(3 * size, 4 * size, .none);
  pages.start.asTypedList(3 * size).fillRange(0, 3 * size, 1);
  print('ready');
  switch (arguments.single) {
${[for (final MapEntry(:key, :value) in _ends.entries) "    case '$key': $value"].join('\n')}
  }
  print('goes on');
}
''');
    final program = await buildByCommand(source.path);
    for (final use in [..._ends.keys, 'none']) {
      final result = (await runTestProgram(program, arguments: [use]))!;
      final goesOn = use == 'none';
      expect(
        result.stdout,
        goesOn ? 'ready\ngoes on\n' : 'ready\n',
        reason: use,
      );
      expect(result.exitCode == 0, goesOn, reason: use);
    }
  });

  test('pages need no runtime', () async {
    final work = Directory.systemTemp.createTempSync('dartc-pages-');
    addTearDown(() => work.deleteSync(recursive: true));
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

@heapless
void main() {
  final pages = Pages.open(1 << 30, .none), size = Pages.size;
  for (var at = 0; at < 100 * size; at += size) {
    if (!pages.tryProtect(at, at + size, .readWrite)) return;
    pages.start[at] = 1;
  }
  pages.discard(0, 100 * size, .read);
  if (pages.start[size] == 0) pages.protect(0, 1, .none);
}
''');
    final program = await buildByCommand(source.path);
    final result = await runTestProgram(program);
    expect(result!.exitCode, 1);
    expect(result.stderr, contains('These are no whole pages.\n'));
    if (Platform.isLinux) expect(File(program).lengthSync(), lessThan(3000));
  });
}

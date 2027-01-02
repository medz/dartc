@Tags(['native'])
@Timeout.factor(4)
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  test('a port receives copies of all that can be sent', () async {
    await expectRuns(await buildByCommand('test/isolates/messages.dart'));
  });

  test('isolates start, are controlled and end', () async {
    await expectRuns(await buildByCommand('test/isolates/lives.dart'));
  });

  test('a kill ends busy isolates at once and those with due timers', () async {
    // The last of them is the first isolate.
    await expectResult(await buildByCommand('test/isolates/killed.dart'), (
      exitCode: 255,
      stdout: 'all is well\n',
      stderr: 'isolate terminated by Isolate.kill\n',
    ));
  });

  test('a kill ends isolates that search without an end', () async {
    final program = await buildByCommand('test/isolates/killed_searches.dart');
    await expectRuns(program, output: 'all is well\n');
  });

  test('a program whose first isolate is ended has failed', () async {
    final program = await buildByCommand('test/isolates/ended.dart');
    for (final (how, status, text) in const [
      ('kill', 255, 'isolate terminated by Isolate.kill\n'),
      ('immediate', 255, 'isolate terminated by Isolate.kill\n'),
      ('timer', 255, 'isolate terminated by Isolate.kill\n'),
      ('other', 255, 'isolate terminated by Isolate.kill\n'),
      ('exit', 255, 'isolate terminated by Isolate.exit\n'),
      ('nothing', 3, ''),
    ]) {
      await expectResult(
        program,
        (exitCode: status, stdout: '', stderr: text),
        arguments: [how],
        reason: how,
      );
    }
  });

  test('each isolate has its own values of the variables', () async {
    await expectRuns(
      await buildByCommand('test/isolates/own_values.dart'),
      output: '''
000 3 main2 3 [main]
[000 200 a199 200 [a], 000 200 b199 200 [b], 000 200 c199 200 [c]]
000 2 inner1 2 [inner]
[sent0, sent1, here] [main0, main1, main2] false
''',
    );
  });

  test('isolates share memory outside of their heaps', () async {
    await expectRuns(
      await buildByCommand('test/isolates/memory.dart'),
      output: '(240000, 80000, -80000)\n[0, 0]\n[0, 0]\n(49, true)\n',
    );
  });

  test('isolates sleep until another one wakes them', () async {
    await expectRuns(
      await buildByCommand('test/isolates/locks.dart'),
      output: '(800000, -400000)\n4999950000\n10001\n(true, false)\n0\n',
    );
  });

  test('messages to an isolate that has ended reach no other', () async {
    await expectRuns(await buildByCommand('test/isolates/late.dart'));
  });

  test('the last message of an isolate gives its large arrays away', () async {
    await expectRuns(await buildByCommand('test/isolates/last_words.dart'));
    await expectRuns(
      await buildByCommand('test/isolates/last_words_of_c.dart'),
    );
  });

  test('isolates wake each other as they look or sleep', () async {
    await expectRuns(await buildByCommand('test/isolates/waking.dart'));
  });

  // Windows has no `malloc` that a program finds by its name.
  test('the C library knows the threads of isolates', () async {
    await expectRuns(
      await buildByCommand('test/isolates/native_memory.dart'),
      output: '[0, 0, 0, 0]\n',
    );
  }, testOn: '!windows');

  test('a heap without room says so and ends the process', () async {
    final program = await buildByCommand('test/isolates/exhausted.dart');
    final result = await runTestProgram(program);
    if (result == null) return;
    expect((result.stdout, result.stderr), ('', 'No memory for the heap.\n'));
    expect(result.exitCode, target.system == .windows ? 3 : 1);
  });

  test('a heap returns the memory of a peak that is over', () async {
    const round = 'true true\n', last = 'node 699999';
    await expectResult(await buildByCommand('test/isolates/returned.dart'), (
      exitCode: 0,
      stdout: '$round$round$round$last $last $last\n' * 2,
      stderr: '',
    ));
  });

  test('a heap returns the memory of a peak as soon as told', () async {
    await expectResult(await buildByCommand('test/isolates/over.dart'), (
      exitCode: 0,
      stdout: 'true\n30\ntrue\n',
      stderr: '',
    ));
  });

  test('a heap takes room for waiting objects only as they come', () async {
    const chains = '499999500000\n499999500000\n499999500000\n';
    await expectResult(await buildByCommand('test/isolates/waiting.dart'), (
      exitCode: 0,
      stdout: '999999\ntrue\n$chains$chains',
      stderr: '',
    ));
  });

  test('threads that mark together find room for waiting objects', () async {
    final four = CompileOptions(target: target, threads: 4);
    await expectRuns(
      await build('test/parallel/waiting.dart', options: four),
      output: '1000000 [299999, 19]\n',
    );
  });

  test('packages are where the configuration says', () async {
    final program = await buildByCommand('test/isolates/packages.dart');
    final work = Directory(
      Directory.systemTemp
          .createTempSync('dartc-packages-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => work.deleteSync(recursive: true));
    final elsewhere = Directory('${work.path}/elsewhere')..createSync();
    final config = File('${work.path}/config.json')
      ..writeAsStringSync('''
{
  "configVersion": 2,
  "packages": [
    {"name": "near", "rootUri": "near", "packageUri": "lib/"},
    {"name": "far", "rootUri": "file:///far/"}
  ]
}''');
    final library = File('${work.path}/near/lib/a b/c.dart')
      ..createSync(recursive: true);
    const uris = [
      'package:near/a b/c.dart',
      'package:far/d.dart',
      'package:other/e.dart',
      'package:near',
      'package:/near/e.dart',
      'package://host/near/e.dart',
      'file:///f.dart',
      'g.dart',
    ];
    Future<List<String>> lines(String? path) async {
      final result = await Process.run(
        program,
        uris,
        environment: {'DARTC_PACKAGE_CONFIG': ?path},
        workingDirectory: elsewhere.path,
      );
      expect(result.stderr, isEmpty);
      return const LineSplitter().convert(result.stdout as String);
    }

    final found = [
      '${config.uri}',
      '${library.uri}',
      'file:///far/d.dart',
      for (var i = 0; i < 4; i++) 'null',
      ...['file:///f.dart', 'g.dart'],
    ];
    expect(await lines(config.path), found);
    // The path is relative to the current directory, the roots to the file.
    expect(await lines('../config.json'), found);
    expect(await lines(null), [
      for (var i = 0; i < 7; i++) 'null',
      ...found.skip(7),
    ]);
    // A configuration that is not there leads nowhere.
    expect(await lines('none.json'), [
      '${elsewhere.uri}none.json',
      for (var i = 0; i < 6; i++) 'null',
      ...found.skip(7),
    ]);

    String text(String path) => latin1.decode(File(path).readAsBytesSync());
    final bytes = text(program);
    expect(bytes, contains('DARTC_PACKAGE_CONFIG'));
    expect(bytes, isNot(contains(Directory.current.path)));
    // Only a program that asks reads a configuration.
    final other = await buildByCommand('test/isolates/messages.dart');
    expect(text(other), isNot(contains('DARTC_PACKAGE_CONFIG')));
  });
}

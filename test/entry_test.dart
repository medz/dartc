/// What a command is for that names a package or no file.
@TestOn('!windows')
@Tags(['native'])
// Each start of a checkout's compiler takes seconds.
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:dartc_command/src/format.dart';
import 'package:test/test.dart';

import '../pub/dartc_packages/test/support/server.dart';
import 'support/entry.dart';

void main() {
  group('dartc', () {
    setUp(startServer);
    test('runs what a package of the project offers', _installed);
    test('runs a package that the project does not have', _fetched);
    test('formats with one version of the formatter', _formatted);
    test('does not take a slip for a package', _mistaken);
    test('says how to build what it built before', _builtBefore);
    test('works on a project without the name of a file', _project);
    test('checks all of a project', _whole);
    test('tells what is wrong and what to write', _told);
    test('runs the tests of a workspace', _tests);
    test(
      'keeps a program until something changes',
      _kept,
      skip: builtDartc == null ? 'A checkout keeps none' : false,
    );
  });
}

Future<void> _installed() async {
  offer(
    'many',
    '1.2.0',
    ['one', 'two', 'inner'],
    executables: {'one': null, 'second': 'two'},
  );
  offer('single', '1.0.0', ['only']);
  offer('library', '1.0.0', []);
  write('app/pubspec.yaml', '''
$app
dependencies: {many: any, single: any, library: any}
''');
  final (code, output, _) = await dartc(['many:second', '-o', '--help']);
  expect((code, output), (0, 'two 1.2.0 [-o, --help]\n'));
  expect(await dartc(['single', 'run']), (0, 'only 1.0.0 [run]\n', ''));
  expect(await dartc(['many:inner']), (0, 'inner 1.2.0 []\n', ''));
  const programs = '  dartc many:one\n  dartc many:second\n';
  expect(await dartc(['many']), (64, '', 'many has 2 programs:\n$programs'));
  expect(await dartc(['run', 'many:x']), (
    64,
    '',
    'many has no program "x", but:\n$programs',
  ));
  expect(await dartc(['library']), (64, '', 'library has no program.\n'));
}

Future<void> _fetched() async {
  offer('tool', '1.0.0', ['tool']);
  offer('tool', '1.5.0', ['tool']);
  write('app/pubspec.yaml', app);
  const hint =
      'tool 1.5.0 is not in this project. To keep it: dartc add -d tool\n';
  expect(await dartc(['tool', 'a']), (0, 'tool 1.5.0 [a]\n', hint));
  if (builtDartc != null) {
    // Its files are new too, but the next time runs the same program.
    final program = File(
      '${work.path}/cache/packages/tool/.dart_tool/dartc/run/@tool/tool/'
      'program/tool',
    );
    final made = program.lastModifiedSync();
    expect(await dartc(['tool', 'b']), (0, 'tool 1.5.0 [b]\n', hint));
    expect(program.lastModifiedSync(), made);
  }
  expect(
    File('${work.path}/app/pubspec.yaml').readAsStringSync(),
    app,
    reason: 'It is not added.',
  );
  // Where no project is, there is nothing to add it to.
  offer('tool', '2.0.0', ['tool']);
  final asked = server.asked.length;
  expect(await dartc(['tool'], directory: 'none'), (0, 'tool 1.5.0 []\n', ''));
  expect(server.asked, hasLength(asked));
  expect(await dartc(['tool@1.0.0']), (0, 'tool 1.0.0 []\n', ''));
  expect(await dartc(['tool@^1.0.0']), (0, 'tool 1.5.0 []\n', ''));
  // A day later there can be another version.
  final last = File('${work.path}/cache/packages/tool/asked');
  final before = DateTime.now().subtract(const Duration(hours: 25));
  last.setLastModifiedSync(before);
  expect(await dartc(['tool'], directory: 'none'), (0, 'tool 2.0.0 []\n', ''));
  // Another server has other packages.
  final other = await PackageServer.start(), first = server;
  addTearDown(other.close);
  server = other;
  url = other.url;
  offer('tool', '7.0.0', ['tool']);
  const latest = (0, 'tool 7.0.0 []\n', '');
  expect(await dartc(['tool'], directory: 'none'), latest);
  // Without a server, the last one is good enough.
  await first.close();
  await other.close();
  last.setLastModifiedSync(before);
  expect(await dartc(['tool'], directory: 'none'), latest);
}

Future<void> _formatted() async {
  expect(
    File('pubspec.lock').readAsStringSync(),
    matches('dart_style:\n(    .*\n)+    version: "$formatterVersion"\n'),
    reason: 'dartc formats as the other tools of this repository do.',
  );
  offer('dart_style', formatterVersion, ['format']);
  offer('dart_style', '99.0.0', ['format']);
  write('app/pubspec.yaml', '$app\ndependencies: {dart_style: any}\n');
  await dartc(['install']);
  const name = 'format $formatterVersion';
  expect(await dartc(['format']), (0, '$name [.]\n', ''));
  final asked = server.asked.length;
  final last = File(
    '${work.path}/cache/packages/dart_style%40$formatterVersion/asked',
  );
  last.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
  expect(await dartc(['format', 'a.dart', '--check', 'lib']), (
    0,
    '$name [--output=none, --set-exit-if-changed, a.dart, lib]\n',
    '',
  ));
  expect(server.asked, hasLength(asked), reason: 'Its version stays.');
  // From below, it is the same project.
  write('app/bin/app.dart', '');
  write('none/a.dart', '');
  final (_, below, _) = await dartc(['format'], directory: 'app/bin');
  expect(below, endsWith('/app]\n'));
  expect(await dartc(['format'], directory: 'none'), (0, '$name [.]\n', ''));
}

Future<void> _mistaken() async {
  offer('biuld', '1.0.0', ['biuld']);
  offer('path_finder', '1.0.0', ['path_finder']);
  write('app/pubspec.yaml', '$app\ndependencies: {path_finder: any}\n');
  await dartc(['install']);
  expect(await dartc(['biuld', 'main.dart']), (
    64,
    '',
    'There is no command "biuld".\n'
        'If you mean "build", run "dartc build".\n'
        'To run the package biuld, run "dartc run biuld".\n',
  ));
  expect(server.asked.where((path) => path.contains('biuld')), isEmpty);
  // Who ran it once is not asked again.
  expect((await dartc(['run', 'biuld'])).$2, 'biuld 1.0.0 []\n');
  expect((await dartc(['biuld'])).$2, 'biuld 1.0.0 []\n');
  // An answer is remembered, also if options stand in front.
  write('cache/commands/chek', '');
  write('app/a.dart', 'int a = "a";');
  final corrected = await dartc(['-Da=b', 'chek', 'a.dart']);
  expect(corrected.$1, 1);
  expect(corrected.$3, startsWith('"chek" is taken for "check".\na.dart:1:9'));
  final (code, _, errors) = await dartc(['upgrade']);
  expect(code, 64);
  expect(errors, contains('To update packages, run "dartc update".'));
  expect(await dartc(['path_findr']), (
    64,
    '',
    'There is no command, file or package "path_findr". '
        'Did you mean path_finder?\n'
        'Run "dartc --help" for the commands.\n',
  ));
}

Future<void> _builtBefore() async {
  write('app/a.dart', 'void main(List<String> given) => print(given);');
  for (final (options, rest, advises) in [
    (<String>[], ['-o', 'a'], true),
    (['-Da=b'], ['--symbols', '--output=a'], true),
    // None of these built a program.
    (<String>[], ['-o'], false),
    (<String>[], ['-o', 'a', 'input'], false),
    (<String>[], ['-o', 'a', '--verbose'], false),
    (<String>[], ['--', '-o', 'a'], false),
    (<String>[], ['--symbols'], false),
    (['run'], ['-o', 'a'], false),
    // Tools read the errors as JSON.
    (['--diagnostics=json'], ['-o', 'a'], false),
  ]) {
    final all = [...options, 'a.dart', ...rest];
    final (code, output, errors) = await dartc(all);
    expect((code, output), (0, '$rest\n'));
    final advice = contains('start the command with "dartc build"');
    expect(errors, advises ? advice : isEmpty, reason: '$all');
  }
}

Future<void> _project() async {
  write('app/pubspec.yaml', app);
  expect(await dartc(['run']), (
    64,
    '',
    'app has no program in bin/. Name a source file, such as app.dart.\n',
  ));
  write('app/bin/server.dart', 'void main() => print("server");');
  expect(await dartc(['run']), (0, 'server\n', ''));
  write('app/bin/app.dart', 'void main(List<String> a) => print("app \$a");');
  expect(await dartc(['app', 'x']), (0, 'app [x]\n', ''));
  expect(await dartc(['bin/server.dart']), (0, 'server\n', ''));
  // From below, it is the same project.
  expect(await dartc(['run'], directory: 'app/bin'), (0, 'app []\n', ''));
  expect(await dartc(['build']), (0, 'Wrote build/app.\n', ''));
  final built = await Process.run('${work.path}/app/build/app', ['1']);
  expect(built.stdout, 'app [1]\n');
  expect(await dartc(['build', 'bin/server.dart']), (
    0,
    'Wrote build/server.\n',
    '',
  ));
  File('${work.path}/app/bin/app.dart').deleteSync();
  write('app/bin/client.dart', 'void main() {}');
  expect(await dartc(['build']), (
    64,
    '',
    'app has 2 programs:\n  bin/client.dart\n  bin/server.dart\n',
  ));
}

Future<void> _whole() async {
  write('app/pubspec.yaml', '''
$app
workspace: [pub/member]
dependencies: {vendored: {path: vendored}}
''');
  write('app/vendored/pubspec.yaml', 'name: vendored\n$environment');
  write('app/vendored/tool/a.dart', 'int a = "of a dependency";');
  write('app/pub/member/pubspec.yaml', '''
name: member
environment: {sdk: ^3.14.0}
resolution: workspace
''');
  write('app/lib/app.dart', 'part "src/part.dart";');
  write('app/lib/src/part.dart', '// It is one.\npart of "../app.dart";');
  write('app/bin/app.dart', 'import "package:app/app.dart";');
  // What others made is not checked.
  write('app/.hidden/a.dart', 'int a = "hidden";');
  write('app/build/a.dart', 'int a = "built";');
  write('app/pub/member/build/a.dart', 'int a = "built";');
  write('app/example/pubspec.yaml', 'name: example');
  write('app/example/a.dart', 'int a = "of another package";');
  expect(await dartc(['check']), (
    0,
    'No errors.\n',
    '1 package is installed.\n',
  ));
  write(r'app/tool/build/$a.dart', 'int a = "tool";');
  write('app/pub/member/lib/member.dart', 'int a = "member";');
  final (code, _, errors) = await dartc(['check']);
  expect(code, 1);
  expect(errors, contains(r'tool/build/$a.dart:1:9: '));
  expect(errors, contains('pub/member/lib/member.dart:1:9: '));
  expect(errors, isNot(contains('hidden')));
}

Future<void> _told() async {
  offer('app', '1.0.0', ['app']);
  server.add(
    'phone',
    '1.0.0',
    dependencies: {
      'flutter': {'sdk': 'flutter'},
    },
  );
  write('none/app.dart', 'void main() => print("file");');
  expect(await dartc(['app'], directory: 'none'), (
    64,
    '',
    'There is no command or package "app" here.\n'
        'To run the file, run "dartc app.dart".\n'
        'To run a package from the server, run "dartc run app".\n',
  ));
  expect((await dartc(['run', 'app'], directory: 'none')).$2, 'app 1.0.0 []\n');
  final (_, help, _) = await dartc(['build', '--help'], directory: 'none');
  expect(await dartc(['help', 'build'], directory: 'none'), (0, help, ''));
  expect(await dartc(['help', 'app.dart'], directory: 'none'), (
    64,
    '',
    'There is no command "app.dart".\nRun "dartc --help" for the commands.\n',
  ));
  write('app/pubspec.yaml', app);
  write('app/bin/app.dart', 'void main(List<String> a) => print(a);');
  // Others take what follows `run` for an argument.
  expect(await dartc(['run', 'phone']), (
    64,
    '',
    'phone from $url needs Flutter, which dartc does not support yet.\n'
        'To give "phone" to the program of this project, '
        'run "dartc run app phone".\n',
  ));
  final (code, _, data) = await dartc(['run', '--diagnostics=json', 'phone']);
  expect(code, 64);
  expect(data, startsWith('{"message":"phone from'));
  expect((await dartc(['run', 'app', 'phone'])).$2, '[phone]\n');
  expect(await dartc(['test']), (
    64,
    '',
    'There are no tests. They belong into test/, in files whose names end in '
        '_test.dart.\n',
  ));
}

Future<void> _tests() async {
  write('app/pubspec.yaml', '$app\nworkspace: [one, two, none]\n');
  for (final name in ['one', 'two', 'none']) {
    write(
      'app/$name/pubspec.yaml',
      'name: $name\nresolution: workspace\n$environment',
    );
  }
  write('app/one/test/a_test.dart', 'void main() => print("one");');
  write('app/two/test/b_test.dart', 'void main() => print("two");');
  write('app/two/lib/two.dart', '');
  expect(await dartc(['test']), (
    64,
    '',
    'The tests need package:test. Run "dartc add -d test".\n',
  ));
  expect(await dartc(['test', '--diagnostics=json']), (
    64,
    '',
    '{"message":"The tests need package:test. Run \\"dartc add -d test\\"."}\n',
  ));
  offerTest();
  await dartc(['add', '-d', 'test', 'test_core', 'test_api']);
  final (code, output, _) = await dartc(['test']);
  expect(code, 0);
  expect(output, contains('one/test/a_test.dart: one\n'));
  expect(output, contains('two/test/b_test.dart: two\n'));
  expect(output, contains('All 2 files passed.\n'));
  final (_, inner, _) = await dartc(['test'], directory: 'app/two/lib');
  expect(inner, contains('two/test/b_test.dart: two\n1 file passed.\n'));
}

Future<void> _kept() async {
  write('app/pubspec.yaml', app);
  write('app/lib/a.dart', 'const a = 1;');
  write('app/bin/app.dart', '''
import 'package:app/a.dart';
void main() => print('\$a \${const String.fromEnvironment('b')}');
''');
  final program = File(
    '${work.path}/app/.dart_tool/dartc/run/bin/app.dart/program/app',
  );
  Future<DateTime> expectSaid(String text, [List<String> options = const []]) {
    return dartc(['run', ...options, 'bin/app.dart']).then((result) {
      expect(result.$2, '$text\n');
      return program.lastModifiedSync();
    });
  }

  // A file that is as new as the program is read again.
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));
  await settle();
  await dartc(['install']);
  final first = await expectSaid('1 ');
  expect(await expectSaid('1 '), first);
  final defined = await expectSaid('1 2', ['-Db=2']);
  expect(defined, isNot(first));
  write('app/lib/a.dart', 'const a = 3;');
  await expectSaid('3 ');
  // A damaged program is not run.
  await settle();
  await expectSaid('3 ');
  File('${program.parent.parent.path}/record').deleteSync();
  program.writeAsStringSync('damaged');
  await expectSaid('3 ');
  // No name of a program is that of a file beside it.
  for (final name in ['record', 'lock']) {
    write('app/tool/$name.dart', 'void main() => print("$name");');
    await settle();
    for (var i = 0; i < 2; i++) {
      expect(await dartc(['tool/$name.dart']), (0, '$name\n', ''));
    }
  }
  // A link can lead to another file, which did not change.
  write('app/tool/one.dart', 'void main() => print("one");');
  write('app/tool/two.dart', 'void main() => print("two");');
  final link = Link('${work.path}/app/tool/it.dart')..createSync('one.dart');
  await settle();
  for (final target in ['one', 'two']) {
    link.updateSync('$target.dart');
    expect((await dartc(['tool/it.dart'])).$2, '$target\n');
  }
  // Two at once wait for each other.
  write('app/lib/a.dart', 'const a = 4;');
  final all = await Future.wait([
    for (var i = 0; i < 4; i++) dartc(['bin/app.dart']),
  ]);
  expect(all, everyElement((0, '4 \n', '')));
}

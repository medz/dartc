/// What a command is for that names a package or no file.
@TestOn('!windows')
@Tags(['native'])
// Each start of a checkout's compiler takes seconds.
@Timeout.factor(8)
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../pub/dartc_packages/test/support/server.dart';

final _built = Platform.environment['DARTC'];

/// The program and first arguments of `dartc`: the one that `DARTC` names, or
/// else that of this checkout.
final _command = switch (_built) {
  final built? => [built],
  null => [
    Platform.resolvedExecutable,
    File('pub/dartc_command/bin/dartc.dart').absolute.path,
  ],
};
late Directory _work;
late PackageServer _server;
late String _url;

void _write(String name, String text) => File('${_work.path}/$name')
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

/// What dartc says to [arguments] in [directory], and its exit code. Nobody
/// answers what it asks.
Future<(int, String, String)> _dartc(
  List<String> arguments, {
  String directory = 'app',
  Map<String, String> environment = const {},
}) async {
  final result = await Process.run(
    _command.first,
    [..._command.skip(1), ...arguments],
    workingDirectory: '${_work.path}/$directory',
    environment: {
      'PUB_HOSTED_URL': _url,
      'PUB_CACHE': '${_work.path}/pub',
      'DARTC_CACHE': '${_work.path}/cache',
      ...environment,
    },
  );
  return (result.exitCode, '${result.stdout}', '${result.stderr}');
}

/// Offers a package whose [programs] each tell their name, its version and
/// their arguments.
void _offer(
  String name,
  String version,
  List<String> programs, {
  Map<String, String?> executables = const {},
}) => _server.add(
  name,
  version,
  archive: archiveOf({
    'pubspec.yaml': jsonEncode({
      'name': name,
      'version': version,
      'environment': {'sdk': '^3.0.0'},
      'executables': executables,
    }),
    'lib/$name.dart': 'const version = "$version";\n',
    for (final program in programs)
      'bin/$program.dart':
          'import "package:$name/$name.dart";\n'
          'void main(List<String> all) => print("$program \$version \$all");\n',
  }),
);

const _environment = 'environment: {sdk: ^3.14.0}\n';
const _app = 'name: app\n$_environment';

void main() {
  group('dartc', () {
    setUp(() async {
      final made = Directory.systemTemp.createTempSync('dartc-entry-');
      _work = Directory(made.resolveSymbolicLinksSync());
      Directory('${_work.path}/none').createSync();
      _server = await PackageServer.start();
      _url = _server.url;
      addTearDown(() async {
        await _server.close();
        _work.deleteSync(recursive: true);
      });
    });
    test('runs what a package of the project offers', _installed);
    test('runs a package that the project does not have', _fetched);
    test('does not take a slip for a package', _mistaken);
    test('works on a project without the name of a file', _project);
    test('checks all of a project', _whole);
    test('starts a project', _created);
    test('copies a template', _copied);
    test('runs a package that is a template', _generated);
    test('tells what is wrong and what to write', _told);
    test('runs the tests of a workspace', _tests);
    test(
      'keeps a program until something changes',
      _kept,
      skip: _built == null ? 'A checkout keeps none' : false,
    );
  });
}

Future<void> _installed() async {
  _offer(
    'many',
    '1.2.0',
    ['one', 'two', 'inner'],
    executables: {'one': null, 'second': 'two'},
  );
  _offer('single', '1.0.0', ['only']);
  _offer('library', '1.0.0', []);
  _write('app/pubspec.yaml', '''
$_app
dependencies: {many: any, single: any, library: any}
''');
  final (code, output, _) = await _dartc(['many:second', '-o', '--help']);
  expect((code, output), (0, 'two 1.2.0 [-o, --help]\n'));
  expect(await _dartc(['single', 'run']), (0, 'only 1.0.0 [run]\n', ''));
  expect(await _dartc(['many:inner']), (0, 'inner 1.2.0 []\n', ''));
  const programs = '  dartc many:one\n  dartc many:second\n';
  expect(await _dartc(['many']), (64, '', 'many has 2 programs:\n$programs'));
  expect(await _dartc(['run', 'many:x']), (
    64,
    '',
    'many has no program "x", but:\n$programs',
  ));
  expect(await _dartc(['library']), (64, '', 'library has no program.\n'));
}

Future<void> _fetched() async {
  _offer('tool', '1.0.0', ['tool']);
  _offer('tool', '1.5.0', ['tool']);
  _write('app/pubspec.yaml', _app);
  const hint =
      'tool 1.5.0 is not in this project. To keep it: dartc add -d tool\n';
  expect(await _dartc(['tool', 'a']), (0, 'tool 1.5.0 [a]\n', hint));
  if (_built != null) {
    // Its files are new too, but the next time runs the same program.
    final program = File(
      '${_work.path}/cache/packages/tool/.dart_tool/dartc/run/@tool/tool/'
      'program/tool',
    );
    final made = program.lastModifiedSync();
    expect(await _dartc(['tool', 'b']), (0, 'tool 1.5.0 [b]\n', hint));
    expect(program.lastModifiedSync(), made);
  }
  expect(
    File('${_work.path}/app/pubspec.yaml').readAsStringSync(),
    _app,
    reason: 'It is not added.',
  );
  // Where no project is, there is nothing to add it to.
  _offer('tool', '2.0.0', ['tool']);
  final asked = _server.asked.length;
  expect(await _dartc(['tool'], directory: 'none'), (0, 'tool 1.5.0 []\n', ''));
  expect(_server.asked, hasLength(asked));
  expect(await _dartc(['tool@1.0.0']), (0, 'tool 1.0.0 []\n', ''));
  expect(await _dartc(['tool@^1.0.0']), (0, 'tool 1.5.0 []\n', ''));
  // A day later there can be another version.
  final last = File('${_work.path}/cache/packages/tool/asked');
  final before = DateTime.now().subtract(const Duration(hours: 25));
  last.setLastModifiedSync(before);
  expect(await _dartc(['tool'], directory: 'none'), (0, 'tool 2.0.0 []\n', ''));
  // Another server has other packages.
  final other = await PackageServer.start(), first = _server;
  addTearDown(other.close);
  _server = other;
  _url = other.url;
  _offer('tool', '7.0.0', ['tool']);
  const latest = (0, 'tool 7.0.0 []\n', '');
  expect(await _dartc(['tool'], directory: 'none'), latest);
  // Without a server, the last one is good enough.
  await first.close();
  await other.close();
  last.setLastModifiedSync(before);
  expect(await _dartc(['tool'], directory: 'none'), latest);
}

Future<void> _mistaken() async {
  _offer('biuld', '1.0.0', ['biuld']);
  _offer('path_finder', '1.0.0', ['path_finder']);
  _write('app/pubspec.yaml', '$_app\ndependencies: {path_finder: any}\n');
  await _dartc(['install']);
  expect(await _dartc(['biuld', 'main.dart']), (
    64,
    '',
    'There is no command "biuld".\n'
        'If you mean "build", run "dartc build".\n'
        'To run the package biuld, run "dartc run biuld".\n',
  ));
  expect(_server.asked.where((path) => path.contains('biuld')), isEmpty);
  // Who ran it once is not asked again.
  expect((await _dartc(['run', 'biuld'])).$2, 'biuld 1.0.0 []\n');
  expect((await _dartc(['biuld'])).$2, 'biuld 1.0.0 []\n');
  // An answer is remembered, also if options stand in front.
  _write('cache/commands/chek', '');
  _write('app/a.dart', 'int a = "a";');
  final corrected = await _dartc(['-Da=b', 'chek', 'a.dart']);
  expect(corrected.$1, 1);
  expect(corrected.$3, startsWith('"chek" is taken for "check".\na.dart:1:9'));
  final (code, _, errors) = await _dartc(['upgrade']);
  expect(code, 64);
  expect(errors, contains('To update packages, run "dartc update".'));
  expect(await _dartc(['path_findr']), (
    64,
    '',
    'There is no command, file or package "path_findr". '
        'Did you mean path_finder?\n'
        'Run "dartc --help" for the commands.\n',
  ));
}

Future<void> _project() async {
  _write('app/pubspec.yaml', _app);
  expect(await _dartc(['run']), (
    64,
    '',
    'app has no program in bin/. Name a source file, such as app.dart.\n',
  ));
  _write('app/bin/server.dart', 'void main() => print("server");');
  expect(await _dartc(['run']), (0, 'server\n', ''));
  _write('app/bin/app.dart', 'void main(List<String> a) => print("app \$a");');
  expect(await _dartc(['app', 'x']), (0, 'app [x]\n', ''));
  expect(await _dartc(['bin/server.dart']), (0, 'server\n', ''));
  // From below, it is the same project.
  expect(await _dartc(['run'], directory: 'app/bin'), (0, 'app []\n', ''));
  expect(await _dartc(['build']), (0, 'Wrote build/app.\n', ''));
  final built = await Process.run('${_work.path}/app/build/app', ['1']);
  expect(built.stdout, 'app [1]\n');
  expect(await _dartc(['build', 'bin/server.dart']), (
    0,
    'Wrote build/server.\n',
    '',
  ));
  File('${_work.path}/app/bin/app.dart').deleteSync();
  _write('app/bin/client.dart', 'void main() {}');
  expect(await _dartc(['build']), (
    64,
    '',
    'app has 2 programs:\n  bin/client.dart\n  bin/server.dart\n',
  ));
}

Future<void> _whole() async {
  _write('app/pubspec.yaml', '''
$_app
workspace: [pub/member]
dependencies: {vendored: {path: vendored}}
''');
  _write('app/vendored/pubspec.yaml', 'name: vendored\n$_environment');
  _write('app/vendored/tool/a.dart', 'int a = "of a dependency";');
  _write('app/pub/member/pubspec.yaml', '''
name: member
environment: {sdk: ^3.14.0}
resolution: workspace
''');
  _write('app/lib/app.dart', 'part "src/part.dart";');
  _write('app/lib/src/part.dart', '// It is one.\npart of "../app.dart";');
  _write('app/bin/app.dart', 'import "package:app/app.dart";');
  // What others made is not checked.
  _write('app/.hidden/a.dart', 'int a = "hidden";');
  _write('app/build/a.dart', 'int a = "built";');
  _write('app/pub/member/build/a.dart', 'int a = "built";');
  _write('app/example/pubspec.yaml', 'name: example');
  _write('app/example/a.dart', 'int a = "of another package";');
  expect(await _dartc(['check']), (
    0,
    'No errors.\n',
    '1 package is installed.\n',
  ));
  _write(r'app/tool/build/$a.dart', 'int a = "tool";');
  _write('app/pub/member/lib/member.dart', 'int a = "member";');
  final (code, _, errors) = await _dartc(['check']);
  expect(code, 1);
  expect(errors, contains(r'tool/build/$a.dart:1:9: '));
  expect(errors, contains('pub/member/lib/member.dart:1:9: '));
  expect(errors, isNot(contains('hidden')));
}

Future<void> _told() async {
  _offer('app', '1.0.0', ['app']);
  _server.add(
    'phone',
    '1.0.0',
    dependencies: {
      'flutter': {'sdk': 'flutter'},
    },
  );
  _write('none/app.dart', 'void main() => print("file");');
  expect(await _dartc(['app'], directory: 'none'), (
    64,
    '',
    'There is no command or package "app" here.\n'
        'To run the file, run "dartc app.dart".\n'
        'To run a package from the server, run "dartc run app".\n',
  ));
  expect(
    (await _dartc(['run', 'app'], directory: 'none')).$2,
    'app 1.0.0 []\n',
  );
  final (_, help, _) = await _dartc(['build', '--help'], directory: 'none');
  expect(await _dartc(['help', 'build'], directory: 'none'), (0, help, ''));
  expect(await _dartc(['help', 'app.dart'], directory: 'none'), (
    64,
    '',
    'There is no command "app.dart".\nRun "dartc --help" for the commands.\n',
  ));
  _write('app/pubspec.yaml', _app);
  _write('app/bin/app.dart', 'void main(List<String> a) => print(a);');
  // Others take what follows `run` for an argument.
  expect(await _dartc(['run', 'phone']), (
    64,
    '',
    'phone from $_url needs Flutter, which dartc does not support yet.\n'
        'To give "phone" to the program of this project, '
        'run "dartc run app phone".\n',
  ));
  final (code, _, data) = await _dartc(['run', '--diagnostics=json', 'phone']);
  expect(code, 64);
  expect(data, startsWith('{"message":"phone from'));
  expect((await _dartc(['run', 'app', 'phone'])).$2, '[phone]\n');
  expect(await _dartc(['test']), (
    64,
    '',
    'There are no tests. They belong into test/, in files whose names end in '
        '_test.dart.\n',
  ));
}

Future<void> _created() async {
  // Without `package:test`, all but the tests is there.
  final (code, output, _) = await _dartc(['init', 'My-App'], directory: '.');
  expect(code, 0);
  expect(output, startsWith('Created my_app in My-App.\n'));
  expect(output, contains('\n  cd My-App\n  dartc add -d test\n  dartc run\n'));
  expect(await _dartc(['run'], directory: 'My-App'), (
    0,
    'Hello, world!\n',
    '',
  ));
  final (again, _, errors) = await _dartc(['init'], directory: 'My-App');
  expect((again, errors), (64, 'There is a pubspec.yaml in . already.\n'));
  _offerTest();
  expect(await _dartc(['init', 'near/by'], directory: '.'), (
    0,
    'Created by in near/by.\n\n  cd near/by\n  dartc run\n  dartc test\n',
    '',
  ));
  final pubspec = File('${_work.path}/near/by/pubspec.yaml').readAsStringSync();
  expect(pubspec, contains('dev_dependencies:\n  test: ^1.0.0\n'));
  final (_, spaced, _) = await _dartc(['init', 'My Own'], directory: '.');
  expect(spaced, contains('\n  cd "My Own"\n'));
  // Next to code, there is no example.
  _write('tools/tool/main.dart', 'void main() {}');
  expect(await _dartc(['init'], directory: 'tools'), (
    0,
    'Created tools.\n',
    '',
  ));
  _write('app/app.dart', 'void main() => print("mine");');
  _write('app/.gitignore', 'mine');
  expect(await _dartc(['init']), (0, 'Created app.\n', ''));
  final app = Directory('${_work.path}/app');
  expect([
    for (final it in app.listSync()) it.path.substring(app.path.length + 1),
  ], unorderedEquals(['.gitignore', 'app.dart', 'pubspec.yaml']));
  expect(File('${app.path}/.gitignore').readAsStringSync(), 'mine');
  for (final name in ['test', 'True', 'null']) {
    expect((await _dartc(['init', name])).$1, 64, reason: name);
    expect(Directory('${app.path}/$name').existsSync(), isFalse);
  }
}

/// The template is a repository in which files bear its name.
Future<void> _copied() async {
  _offerTest();
  const kept = "// 'more/old.dart' of package:older/old.dart\n";
  final files = {
    'pubspec.yaml':
        'name: old\n${_environment}resolution: workspace\n'
        'executables:\n  old:\ndev_dependencies:\n  test: ^1.0.0\n',
    'bin/old.dart': "import 'package:old/old.dart';\nvoid main() => tell();\n",
    'lib/old.dart':
        "import 'src/other.dart';\nvoid tell() => print('old \$other');\n",
    'lib/src/other.dart': "import '../old.dart' as all;\nfinal other = 1;\n",
    'test/old_test.dart': "import 'package:old/old.dart';\nvoid main() {}\n",
    'NOTES': "'old.dart' package:old/old.dart",
    'lib/src/kept.dart': kept,
  };
  files.forEach((name, text) => _write('old/$name', text));
  Link('${_work.path}/old/link').createSync('NOTES');
  Future<void> git(List<String> arguments) async {
    final result = await Process.run('git', [
      ...['-c', 'user.name=a', '-c', 'user.email=a@b.c'],
      ...arguments,
    ], workingDirectory: '${_work.path}/old');
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  await git(['init', '--quiet', '-b', 'main']);
  await git(['add', '.']);
  await git(['commit', '--quiet', '-m', 'One']);
  await git(['tag', 'one']);
  _write('old/later', '');
  _write('old/.dart_tool/x', '');
  _write('old/build/x', '');
  // One that is here comes as it is, but without what tools made.
  final (code, output, errors) = await _dartc([
    ...['create', './old', 'My-Shop'],
  ], directory: '.');
  expect((code, errors), (0, ''));
  expect(output, startsWith('Created my_shop in My-Shop from ${_work.path}/'));
  expect(output, endsWith('.\n\n  cd My-Shop\n  dartc run\n  dartc test\n'));
  String read(String name) =>
      File('${_work.path}/My-Shop/$name').readAsStringSync();
  expect(read('later'), '');
  expect(Directory('${_work.path}/My-Shop/build').existsSync(), isFalse);
  expect(Directory('${_work.path}/My-Shop/.git').existsSync(), isFalse);
  expect(read('pubspec.yaml'), contains('name: my_shop\n'));
  expect(read('pubspec.yaml'), contains('executables:\n  my_shop:\n'));
  expect(read('lib/src/other.dart'), startsWith("import '../my_shop.dart'"));
  expect(read('test/my_shop_test.dart'), contains('package:my_shop/my_shop.'));
  expect(read('link'), files['NOTES']);
  expect(read('lib/src/kept.dart'), kept.replaceFirst('old', 'my_shop'));
  expect(await _dartc(['run'], directory: 'My-Shop'), (0, 'old 1\n', ''));

  Directory('${_work.path}/app').createSync();
  // One on GitHub comes at the commit, with a directory or not.
  final (there, told, problem) = await _dartc(
    ['create', 'me/old#one'],
    environment: {
      'GIT_CONFIG_COUNT': '1',
      'GIT_CONFIG_KEY_0': 'url.${_work.path}/.insteadOf',
      'GIT_CONFIG_VALUE_0': 'https://github.com/me/',
    },
  );
  expect((there, problem), (0, ''));
  expect(
    told,
    matches(r'^Created old in old from https://github.com/me/old at '),
  );
  final made = Directory('${_work.path}/app/old');
  expect(File('${made.path}/later').existsSync(), isFalse);
  expect(
    File('${made.path}/lib/old.dart').readAsStringSync(),
    files['lib/old.dart'],
  );

  for (final (arguments, message) in [
    (['../old', 'old'], 'There are files in old already.'),
    (['../none', 'new'], 'is no package'),
    (['my-app'], 'dartc init my-app'),
    (['me/old/../..', 'new'], 'leads out of'),
    (['../old', 'new', 'more'], 'Only one directory'),
    (<String>[], 'dartc init'),
  ]) {
    final (code, _, errors) = await _dartc(['create', ...arguments]);
    expect(code, 64);
    expect(errors, contains(message));
    expect(Directory('${_work.path}/app/new').existsSync(), isFalse);
  }
}

/// The template is a package, whose program runs once the user agrees.
Future<void> _generated() async {
  _offer('site', '1.0.0', ['create', 'site']);
  _write('app/pubspec.yaml', _app);
  final (code, _, errors) = await _dartc(['create', 'site', 'blog']);
  expect(code, 64);
  expect(errors, contains('dartc init site'));
  expect(errors, contains('dartc create --yes site'));
  expect(_server.asked, isEmpty);
  expect(await _dartc(['create', '--yes', 'site', 'blog', '--dark']), (
    0,
    'create 1.0.0 [blog, --dark]\n',
    '',
  ));
  // It is known now, and only in that version.
  expect((await _dartc(['create', 'site', 'blog'])).$1, 0);
  expect((await _dartc(['create', 'site@1.0.0', 'blog'])).$1, 64);
}

/// Offers a `package:test` that runs `main` and nothing else.
void _offerTest() {
  _server
    ..add(
      'test',
      '1.0.0',
      archive: archiveOf({
        'pubspec.yaml': 'name: test\nversion: 1.0.0\n$_environment',
        'lib/test.dart': '''
class Timeout {}
void group(String name, void Function() body, {Timeout? timeout}) => body();
''',
      }),
    )
    ..add(
      'test_core',
      '1.0.0',
      archive: archiveOf({
        'pubspec.yaml': 'name: test_core\nversion: 1.0.0\n$_environment',
        'lib/src/direct_run.dart': '''
Future<bool> directRunTests(Future<void> Function() run) =>
    run().then((_) => true);
''',
      }),
    );
}

Future<void> _tests() async {
  _write('app/pubspec.yaml', '$_app\nworkspace: [one, two, none]\n');
  for (final name in ['one', 'two', 'none']) {
    _write(
      'app/$name/pubspec.yaml',
      'name: $name\nresolution: workspace\n$_environment',
    );
  }
  _write('app/one/test/a_test.dart', 'void main() => print("one");');
  _write('app/two/test/b_test.dart', 'void main() => print("two");');
  _write('app/two/lib/two.dart', '');
  expect(await _dartc(['test']), (
    64,
    '',
    'The tests need package:test. Run "dartc add -d test".\n',
  ));
  expect(await _dartc(['test', '--diagnostics=json']), (
    64,
    '',
    '{"message":"The tests need package:test. Run \\"dartc add -d test\\"."}\n',
  ));
  _offerTest();
  await _dartc(['add', '-d', 'test', 'test_core']);
  final (code, output, _) = await _dartc(['test']);
  expect(code, 0);
  expect(output, contains('one/test/a_test.dart: one\n'));
  expect(output, contains('two/test/b_test.dart: two\n'));
  expect(output, contains('All 2 files passed.\n'));
  final (_, inner, _) = await _dartc(['test'], directory: 'app/two/lib');
  expect(inner, contains('two/test/b_test.dart: two\n1 file passed.\n'));
}

Future<void> _kept() async {
  _write('app/pubspec.yaml', _app);
  _write('app/lib/a.dart', 'const a = 1;');
  _write('app/bin/app.dart', '''
import 'package:app/a.dart';
void main() => print('\$a \${const String.fromEnvironment('b')}');
''');
  final program = File(
    '${_work.path}/app/.dart_tool/dartc/run/bin/app.dart/program/app',
  );
  Future<DateTime> expectSaid(String text, [List<String> options = const []]) {
    return _dartc(['run', ...options, 'bin/app.dart']).then((result) {
      expect(result.$2, '$text\n');
      return program.lastModifiedSync();
    });
  }

  // A file that is as new as the program is read again.
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 50));
  await settle();
  await _dartc(['install']);
  final first = await expectSaid('1 ');
  expect(await expectSaid('1 '), first);
  final defined = await expectSaid('1 2', ['-Db=2']);
  expect(defined, isNot(first));
  _write('app/lib/a.dart', 'const a = 3;');
  await expectSaid('3 ');
  // A damaged program is not run.
  await settle();
  await expectSaid('3 ');
  File('${program.parent.parent.path}/record').deleteSync();
  program.writeAsStringSync('damaged');
  await expectSaid('3 ');
  // No name of a program is that of a file beside it.
  for (final name in ['record', 'lock']) {
    _write('app/tool/$name.dart', 'void main() => print("$name");');
    await settle();
    for (var i = 0; i < 2; i++) {
      expect(await _dartc(['tool/$name.dart']), (0, '$name\n', ''));
    }
  }
  // A link can lead to another file, which did not change.
  _write('app/tool/one.dart', 'void main() => print("one");');
  _write('app/tool/two.dart', 'void main() => print("two");');
  final link = Link('${_work.path}/app/tool/it.dart')..createSync('one.dart');
  await settle();
  for (final target in ['one', 'two']) {
    link.updateSync('$target.dart');
    expect((await _dartc(['tool/it.dart'])).$2, '$target\n');
  }
  // Two at once wait for each other.
  _write('app/lib/a.dart', 'const a = 4;');
  final all = await Future.wait([
    for (var i = 0; i < 4; i++) _dartc(['bin/app.dart']),
  ]);
  expect(all, everyElement((0, '4 \n', '')));
}

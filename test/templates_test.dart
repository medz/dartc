/// How a project starts, with an example or as a copy of another.
@TestOn('!windows')
@Tags(['native'])
// Each start of a checkout's compiler takes seconds.
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/entry.dart';

void main() {
  setUp(startServer);
  test('starts a project', _created);
  test('copies a template', _copied);
  test('copies a package however it is spelled', _spelled);
  test('refuses what is no template', _refused);
  test('writes nothing outside of the project', _escaping);
  test('runs a package that is a template', _generated);
}

Future<void> _created() async {
  // Without `package:test`, all but the tests is there.
  final (code, output, _) = await dartc(['init', 'My-App'], directory: '.');
  expect(code, 0);
  expect(output, startsWith('Created my_app in My-App.\n'));
  expect(output, contains('\n  cd My-App\n  dartc add -d test\n  dartc run\n'));
  expect(await dartc(['run'], directory: 'My-App'), (0, 'Hello, world!\n', ''));
  final (again, _, errors) = await dartc(['init'], directory: 'My-App');
  expect((again, errors), (64, 'There is a pubspec.yaml in . already.\n'));
  offerTest();
  expect(await dartc(['init', 'near/by'], directory: '.'), (
    0,
    'Created by in near/by.\n\n  cd near/by\n  dartc run\n  dartc test\n',
    '',
  ));
  final pubspec = File('${work.path}/near/by/pubspec.yaml').readAsStringSync();
  expect(pubspec, contains('dev_dependencies:\n  test: ^1.0.0\n'));
  final (_, spaced, _) = await dartc(['init', 'My Own'], directory: '.');
  expect(spaced, contains('\n  cd "My Own"\n'));
  // Next to code, there is no example.
  write('tools/tool/main.dart', 'void main() {}');
  expect(await dartc(['init'], directory: 'tools'), (
    0,
    'Created tools.\n',
    '',
  ));
  write('app/app.dart', 'void main() => print("mine");');
  write('app/.gitignore', 'mine');
  expect(await dartc(['init']), (0, 'Created app.\n', ''));
  final app = Directory('${work.path}/app');
  expect([
    for (final it in app.listSync()) it.path.substring(app.path.length + 1),
  ], unorderedEquals(['.gitignore', 'app.dart', 'pubspec.yaml']));
  expect(File('${app.path}/.gitignore').readAsStringSync(), 'mine');
  for (final name in ['test', 'True', 'null']) {
    expect((await dartc(['init', name])).$1, 64, reason: name);
    expect(Directory('${app.path}/$name').existsSync(), isFalse);
  }
}

Future<void> _copied() async {
  offerTest();
  const kept = "// 'more/old.dart' of package:older/old.dart\n";
  final files = {
    'pubspec.yaml':
        'name: old\n${environment}resolution: workspace\n'
        'executables:\n  old:\ndev_dependencies:\n  test: ^1.0.0\n',
    'bin/old.dart': "import 'package:old/old.dart';\nvoid main() => tell();\n",
    'lib/old.dart':
        "import 'src/other.dart';\nvoid tell() => print('old \$other');\n",
    'lib/src/other.dart': "import '../old.dart' as all;\nimport 'a%20b/old.dart';\nfinal other = one;\n",
    'lib/src/a b/old.dart': 'const one = 1;\n',
    'test/old_test.dart': "import 'package:old/old.dart';\nvoid main() {}\n",
    'NOTES': "'old.dart' package:old/old.dart",
    'lib/src/kept.dart': kept,
  };
  files.forEach((name, text) => write('old/$name', text));
  Link('${work.path}/old/link').createSync('NOTES');
  Future<void> git(List<String> arguments) async {
    final result = await Process.run('git', [
      ...['-c', 'user.name=a', '-c', 'user.email=a@b.c'],
      ...arguments,
    ], workingDirectory: '${work.path}/old');
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  await git(['init', '--quiet', '-b', 'main']);
  await git(['add', '.']);
  await git(['commit', '--quiet', '-m', 'One']);
  await git(['tag', 'one']);
  write('old/later', '');
  write('old/.dart_tool/x', '');
  write('old/build/x', '');
  // One that is here comes as it is, but without what tools made.
  final (code, output, errors) = await dartc([
    ...['create', './old', 'My-Shop'],
  ], directory: '.');
  expect((code, errors), (0, ''));
  expect(output, startsWith('Created my_shop in My-Shop from ${work.path}/'));
  expect(output, endsWith('.\n\n  cd My-Shop\n  dartc run\n  dartc test\n'));
  String read(String name) =>
      File('${work.path}/My-Shop/$name').readAsStringSync();
  expect(read('later'), '');
  expect(Directory('${work.path}/My-Shop/build').existsSync(), isFalse);
  expect(Directory('${work.path}/My-Shop/.git').existsSync(), isFalse);
  expect(read('pubspec.yaml'), contains('name: my_shop\n'));
  expect(read('pubspec.yaml'), contains('executables:\n  my_shop:\n'));
  expect(read('lib/src/other.dart'), startsWith("import '../my_shop.dart'"));
  expect(read('test/my_shop_test.dart'), contains('package:my_shop/my_shop.'));
  expect(read('lib/src/other.dart'), contains("import 'a%20b/my_shop.dart'"));
  expect(read('link'), files['NOTES']);
  expect(read('lib/src/kept.dart'), kept.replaceFirst('old', 'my_shop'));
  expect(await dartc(['run'], directory: 'My-Shop'), (0, 'old 1\n', ''));

  Directory('${work.path}/app').createSync();
  // One on GitHub comes at the commit, with a directory or not.
  final (there, told, problem) = await dartc(
    ['create', 'me/old#one'],
    environment: {
      'GIT_CONFIG_COUNT': '1',
      'GIT_CONFIG_KEY_0': 'url.${work.path}/.insteadOf',
      'GIT_CONFIG_VALUE_0': 'https://github.com/me/',
    },
  );
  expect((there, problem), (0, ''));
  expect(
    told,
    matches(r'^Created old in old from https://github.com/me/old at '),
  );
  final made = Directory('${work.path}/app/old');
  expect(File('${made.path}/later').existsSync(), isFalse);
  expect(
    File('${made.path}/lib/old.dart').readAsStringSync(),
    files['lib/old.dart'],
  );
}

/// What a project cannot start from, and names that are not as usual.
Future<void> _refused() async {
  write('old/pubspec.yaml', 'name: old\n$environment');
  write('app/old/mine', '');
  for (final (arguments, message) in [
    (['../old', 'old'], 'There are files in old already.'),
    (['../none', 'new'], 'is no package'),
    (['my-app'], 'dartc init my-app'),
    (['me/old/../..', 'new'], 'leads out of'),
    (['../old', 'new', 'more'], 'Only one directory'),
    (<String>[], 'dartc init'),
  ]) {
    final (code, _, errors) = await dartc(['create', ...arguments]);
    expect(code, 64);
    expect(errors, contains(message));
    expect(Directory('${work.path}/app/new').existsSync(), isFalse);
  }
}

/// Nothing in a template leads what works on the copy out of the project.
Future<void> _escaping() async {
  write('app/other', '');
  final outside = Directory('${work.path}/outside')..createSync();
  for (final (link, target) in [
    ('linked', '../outside'),
    ('linked', '../nothing'),
    ('linked', outside.path),
    ('linked', '${work.path}/zzz/lib'),
    // Without a look at the links, this stays inside.
    ('linked', 'lib/up/../outside'),
  ]) {
    write('zzz/pubspec.yaml', 'name: zzz\n${environment}workspace: [linked]\n');
    write('zzz/lib/zzz.dart', '');
    write('outside/pubspec.yaml', 'name: outside\nresolution: workspace\n');
    Link('${work.path}/zzz/lib/up').createSync('..');
    Link('${work.path}/zzz/$link').createSync(target);
    final (code, _, errors) = await dartc(['create', '../zzz', 'aaa']);
    expect(code, 64, reason: target);
    expect(errors, contains('The template has a link out of it'));
    expect(outside.listSync(), hasLength(1));
    expect(Directory('${work.path}/app/aaa').existsSync(), isFalse);
    Directory('${work.path}/zzz').deleteSync(recursive: true);
  }
  write('zzz/pubspec.yaml', 'name: zzz\n$environment');
  write('zzz/lib/zzz.dart', '');
  write('zzz/lib/aaa.dart', '');
  final (code, _, errors) = await dartc(['create', '../zzz', 'aaa']);
  expect(code, 64);
  expect(errors, contains('The template has another file'));
  expect(Directory('${work.path}/app/aaa').existsSync(), isFalse);
}

Future<void> _spelled() async {
  const lib = "import 'package:old/old.dart';\n";
  for (final (text, expected) in [
    ("'name': old\n$environment", "'name': new\n$environment"),
    (
      '{"name": "old", "executables": {"a": "old"}, ${environment.trim()}, '
          '"resolution": "workspace", "topics": ["old"]}',
      '{"name": "new", "executables": {"a": "new"}, ${environment.trim()}, '
          ' "topics": ["old"]}',
    ),
    (
      'name: old\r\nresolution: workspace\r\nexecutables:\r\n  a: old\r\n  old-b:\r\n'
          '${environment.trim()}\r\n',
      'name: new\r\nexecutables:\r\n  a: new\r\n  old-b:\r\n${environment.trim()}\r\n',
    ),
  ]) {
    write('old/pubspec.yaml', text);
    write('old/lib/old.dart', lib);
    write('old/pubspec_overrides.yaml', 'resolution: workspace\n');
    Link('${work.path}/old/lib/alias.dart').createSync('old.dart');
    write(
      'old/example/pubspec.yaml',
      'name: old_example\n${environment}dependencies:\n  old:\n    path: ../\n',
    );
    // It is in what it is a copy of.
    final (code, _, errors) = await dartc([
      ...['create', '.', 'lib/new'],
    ], directory: 'old');
    expect((code, errors), (0, ''));
    final made = '${work.path}/old/lib/new';
    String read(String name) => File('$made/$name').readAsStringSync();
    expect(read('pubspec.yaml'), expected);
    expect(read('pubspec_overrides.yaml'), '');
    expect(read('lib/alias.dart'), lib.replaceAll('old', 'new'));
    expect(Directory('$made/lib/new').existsSync(), isFalse);
    expect(
      read('example/pubspec.yaml'),
      'name: old_example\n${environment}dependencies:\n  new:\n    path: ../\n',
    );
    Directory('${work.path}/old').deleteSync(recursive: true);
  }
}

/// The template is a package, whose program runs once the user agrees.
Future<void> _generated() async {
  offer('site', '1.0.0', ['create', 'site']);
  write('app/pubspec.yaml', app);
  final (code, _, errors) = await dartc(['create', 'site', 'blog']);
  expect(code, 64);
  expect(errors, contains('dartc init site'));
  expect(errors, contains('dartc create --yes site'));
  expect(server.asked, isEmpty);
  expect(await dartc(['create', '--yes', 'site', 'blog', '--dark']), (
    0,
    'create 1.0.0 [blog, --dark]\n',
    '',
  ));
  // It is known now, and only in that version.
  expect((await dartc(['create', 'site', 'blog'])).$1, 0);
  expect((await dartc(['create', 'site@1.0.0', 'blog'])).$1, 64);
  // Another server can have another package by this name.
  final elsewhere = {'PUB_HOSTED_URL': '$url/other'};
  final other = await dartc(['create', 'site', 'blog'], environment: elsewhere);
  expect(other.$1, 64);
}

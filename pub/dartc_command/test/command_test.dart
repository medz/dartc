import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show hostTarget;
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_command/src/names.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

final _checkout = Directory('pub').existsSync()
    ? Directory.current.uri
    : Directory.current.uri.resolve('../../');
final _libraries = StandardLibraries.read(_checkout);
late Directory _work;

String _source(String text) =>
    (File('${_work.path}/main.dart')..writeAsStringSync(text)).path;

Future<({int code, String output, String errors})> _command(
  List<String> arguments,
) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    _libraries,
    output: output,
    errors: errors,
  );
  return (code: code, output: '$output', errors: '$errors');
}

void main() {
  setUp(() {
    _work = Directory.systemTemp.createTempSync('dartc-command-');
    addTearDown(() => _work.deleteSync(recursive: true));
  });
  group('arguments', _arguments);
  group('usage', _usage);
  _names();
  group('commands', _commands);
  test('packages are installed, added and removed', _packages);
  group('a process', _process);
  group('files', _files);
  group('requests', _requests);
}

void _usage() {
  test('help is given', () async {
    final all = await _command(['--help']);
    expect((all.code, all.errors), (0, ''));
    for (final command in ['build', 'run', 'check', 'add', 'install']) {
      expect(all.output, contains('\n  $command '));
      final help = await _command([command, '-h']);
      expect((help.code, help.errors), (0, ''));
      expect(help.output, contains('\nUsage: dartc $command '));
      final widest = help.output.split('\n').map((line) => line.length);
      expect(widest.every((length) => length <= 84), isTrue);
    }
    // What stands behind a program is for that.
    final run = await _command(['run', '--help']);
    expect((await _command(['-Da=b', '-h', 'x.dart'])).output, run.output);
  });

  test('the version is told', () async {
    expect((await _command(['--version'])).output, startsWith('dartc '));
  });
}

void _arguments() {
  for (final (arguments, told) in [
    (<String>[], 'Usage: '),
    (['build', 'a'], 'There is no file "a".'),
    (
      ['build', '--emit=object', 'a.dart'],
      'Name the library to write with -o.',
    ),
    (['bild', 'a.dart'], 'If you mean "build", run "dartc build".'),
    (['pub', 'get'], 'To install packages, run "dartc install".'),
    (['-o', 'x', 'a.dart'], 'Without a command, dartc runs a program.'),
    (
      ['build', 'a.dart', '-o', 'x', 'b.dart'],
      'Only one source file can be given: b',
    ),
    (['build', 'a.dart', '-o'], 'Missing value for -o.'),
    (['build', 'a.dart', '-o', 'x', '--fast'], 'Unknown option: --fast'),
    (
      ['build', 'a.dart', '-o', 'x', '--kind=exe'],
      'Unknown option: --kind=exe',
    ),
    (['build', 'a.dart', '-o', 'x', '--symbols=1'], '--symbols takes no value'),
    (
      ['build', 'a.dart', '-o', 'x', '--emit=dll'],
      'object, static or shared: dll',
    ),
    (['build', 'a.dart', '-o', 'x', '--diagnostics=xml'], 'text or json: xml'),
    (['upgrade'], 'To update packages, run "dartc update".'),
    (['install', 'http'], 'To add a package, run "dartc add http".'),
    (['install', '--dev'], 'dartc install does not take --dev.'),
    (['add', '-d'], 'Name a package, such as http.'),
    (['remove'], 'Name a package, such as http.'),
    (['check', 'a.dart', '--split'], 'dartc check does not take --split.'),
    (['run', '-o', 'x', 'a.dart'], 'dartc run does not take --output.'),
    (['build', 'a.dart', '-o', 'x', '--target', 'vax'], 'Unknown target: vax'),
    (['build', 'a.dart', '-o', 'x', '-D', 'name'], 'Expected name=value: name'),
    (
      ['build', 'a.dart', '-o', 'x', '-Ddart.x=1'],
      'Only the compiler tells what',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--threads=0'],
      'Expected --threads <number>',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--header=x.h'],
      'Only libraries have headers.',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--isolate-per-thread'],
      'Only a library has an isolate for each thread.',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--asset=a'],
      'Expected --asset <id>=<supply>',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--emit=static', '--no-hooks'],
      '--no-hooks is for programs.',
    ),
    (
      ['build', 'a.dart', '-o', 'x', '--emit=static', '--install-name=a'],
      'Only macOS shared libraries have an install name.',
    ),
  ]) {
    _refuses(arguments, told);
  }
}

void _refuses(List<String> arguments, String told) {
  test('${arguments.join(' ')} is not understood', () async {
    final result = await _command(arguments);
    expect((result.code, result.output), (64, ''));
    expect(result.errors, contains(told));
  });
}

void _names() {
  test('names that differ by a slip are near', () {
    for (final (name, other, isIt) in [
      ('biuld', 'build', true),
      ('bild', 'build', true),
      ('buildd', 'build', true),
      ('guild', 'build', true),
      ('tset', 'test', true),
      ('un', 'run', true),
      ('built', 'build', true),
      ('builder', 'build', false),
      ('bulid_', 'build', false),
      ('rest', 'run', false),
      ('sett', 'test', false),
      ('a', 'b', true),
      ('', 'ab', false),
    ]) {
      expect(isNear(name, other), isIt, reason: '$name $other');
      expect(isNear(other, name), isIt, reason: '$other $name');
    }
  });
}

void _process() {
  // Tests that call the compiler here must find what those that start it do.
  test('what one process builds at once is what it builds alone', () async {
    Future<List<int>> built(int program, String output) async {
      final source = File('${_work.path}/$program.dart')
        ..writeAsStringSync('''
final class Item(final int number);
void main() => print([for (var i = 0; i < 9; i++) Item(i * $program)]
    .map((item) => '\${item.number}').join(' ' * $program));
''');
      final to = '${_work.path}/$output';
      final result = await _command(['build', source.path, '-o', to]);
      expect(result, (code: 0, output: '', errors: ''));
      return File(to).readAsBytesSync();
    }

    final together = await [for (var i = 1; i <= 3; i++) built(i, 'together$i')]
        .wait;
    for (final (i, bytes) in together.indexed) {
      expect(await built(i + 1, 'alone${i + 1}'), bytes);
    }
  }, tags: 'native');
}

void _commands() {
  test('a program is run with its arguments and its exit code', () async {
    final source = _source(r'''
import 'dart:io';
import 'dart:isolate';
void main(List<String> arguments) {
  File(arguments.first).writeAsStringSync(
    '${arguments.skip(1)} ${File(Platform.resolvedExecutable).parent.path}\n'
    '${Isolate.packageConfigSync?.toFilePath()}',
  );
  exitCode = 7;
}
''');
    final packages = File('${_work.path}/.dart_tool/package_config.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"packages": []}');
    final told = File('${_work.path}/told');
    final ran = await _command(['run', source, told.path, '--help', '-x']);
    expect(ran, (code: 7, output: '', errors: ''));
    final [first, config] = told.readAsLinesSync();
    expect(config, packages.path);
    final [given, directory] = first.split(') ');
    expect(given, '(--help, -x');
    expect(Directory(directory).existsSync(), isFalse);
  }, tags: 'native');

  test('a program is checked, and its errors are data for tools', () async {
    final source = _source('int a = 1;\nint b = c;\n');
    final text = await _command(['check', source]);
    expect((text.code, text.output), (1, ''));
    expect(text.errors, contains('main.dart:2:9: '));
    final data = await _command(['check', '--diagnostics=json', source]);
    expect(data.code, 1);
    final [error, end] = data.errors.split('\n');
    expect(end, isEmpty);
    expect(jsonDecode(error), {
      'path': File(source).resolveSymbolicLinksSync(),
      'line': 2,
      'column': 9,
      'length': 1,
      'message': isNotEmpty,
      'text': 'int b = c;',
    });
    // A library needs no main.
    _source('int a = 1;');
    expect(await _command(['check', source]), (
      code: 0,
      output: 'No errors.\n',
      errors: '',
    ));
  });

  test('the times of a build are told', () async {
    final built = await _command([
      ...['build', _source('void main() => print(3);'), '--timings'],
      ...['--no-optimize', '--output', '${_work.path}/program'],
    ]);
    expect((built.code, built.output), (0, ''));
    expect(
      built.errors,
      matches(RegExp(r'ms  translate\n(.*\n)*.* ms  in all')),
    );
  });
}

Future<void> _packages() async {
  final before = Directory.current;
  addTearDown(() => Directory.current = before);
  File('${_work.path}/near/pubspec.yaml')
    ..createSync(recursive: true)
    ..writeAsStringSync('name: near\nenvironment: {sdk: ^3.14.0}\n');
  File('${_work.path}/near/lib/near.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync('const near = 3;');
  File('${_work.path}/pubspec.yaml').writeAsStringSync('''
name: app
environment:
  sdk: ^3.14.0
dependencies:
  near:
    path: near
''');
  Directory.current = _work;
  final refused = await _command(['install', '--locked']);
  expect((refused.code, refused.output), (1, ''));
  expect(refused.errors, '''
pubspec.lock does not fit pubspec.yaml:
  There is no such file.
  + near 0.0.0
Run "dartc install" and commit pubspec.lock.
''');
  final source = _source('''
import 'package:near/near.dart';
void main() => print(near);
''');
  // Other commands install what is not there, and say so once.
  // What a link leads to counts, not what is around the link.
  File('${_work.path}/links/pubspec.yaml')
    ..parent.createSync()
    ..writeAsStringSync('damaged');
  final link = Link('${_work.path}/links/app.dart')..createSync(source);
  expect(await _command(['check', link.path]), (
    code: 0,
    output: 'No errors.\n',
    errors: '1 package is installed.\n',
  ));
  expect(await _command(['check', source]), (
    code: 0,
    output: 'No errors.\n',
    errors: '',
  ));
  expect(await _command(['install']), (
    code: 0,
    output: '1 package is installed.\n',
    errors: '',
  ));
  expect(
    (await _command(['update'])).output,
    'Nothing newer fits pubspec.yaml.\n',
  );
  expect((await _command(['remove', 'near'])).output, '- near\n');
  expect((await _command(['add', '-d', './near'])).output, '+ near 0.0.0\n');
  final pubspec = File('${_work.path}/pubspec.yaml');
  expect(
    pubspec.readAsStringSync(),
    endsWith('dev_dependencies:\n  near:\n    path: near\n'),
  );
  // Problems with packages are JSON too for those who read that.
  pubspec
    ..writeAsStringSync(
      'name: app\nenvironment: {sdk: ^3.14.0}\n'
      'dependencies: {near: {path: far}}\n',
    )
    ..setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
  final failed = await _command(['check', '--diagnostics=json', source]);
  expect(failed.code, 1);
  expect(jsonDecode(failed.errors), {'message': contains('There is no ')});
}

void _files() {
  test('a program knows what its command defines', () async {
    final source = _source('''
const isSet = bool.fromEnvironment('set');
void main() => print(isSet ? 7 : 1);
''');
    final program = '${_work.path}/made/program';
    final built = await _command([
      'build',
      source,
      '-Dset=true',
      '--asset=extra=system:none',
      '--report-assets',
      '-o',
      program,
    ]);
    expect(built, (
      code: 0,
      output: 'extra: not referenced, left out\n',
      errors: '',
    ));
    final run = await Process.run(program, const []);
    expect((run.exitCode, run.stdout, run.stderr), (0, '7\n', ''));
  }, tags: 'native');

  test('C calls a library through its header', () async {
    final library = '${_work.path}/sum.a';
    final built = await _command([
      'build',
      _checkout.resolve('test/assets/add.dart').toFilePath(),
      '--emit=static',
      '--header=${_work.path}/include/sum.h',
      '-o',
      library,
    ]);
    expect(built, (code: 0, output: '', errors: ''));
    final caller = File('${_work.path}/caller.c')
      ..writeAsStringSync('''
#include <stdio.h>
#include "include/sum.h"
int main(void) { printf("%lld\\n", (long long)add(2, 3)); }
''');
    final cc = await Process.run('cc', [
      caller.path,
      library,
      '-o',
      '${_work.path}/caller',
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
    final run = await Process.run('${_work.path}/caller', const []);
    expect((run.exitCode, run.stdout), (0, '5\n'));
  }, tags: 'native');

  test('a program that is refused leaves the output as it was', () async {
    final program = File('${_work.path}/program')..writeAsStringSync('old');
    for (final (text, told) in [
      ("int x = 'a'; void main() {}", 'main.dart:1:9: '),
      (
        "import 'dart:ffi'; void main() => f(1); "
            '@Native<Void Function(VarArgs<(Handle,)>)>() '
            'external void f(Object o);',
        'main.dart:1:35: error: not supported yet: calling an external function',
      ),
    ]) {
      final result = await _command([
        'build',
        _source(text),
        '-o',
        program.path,
      ]);
      expect((result.code, result.output), (1, ''));
      expect(result.errors, contains(told));
      expect(program.readAsStringSync(), 'old');
    }
  });
}

@Native<Pointer<Void> Function(Size, Size)>(symbol: 'calloc')
external Pointer<Void> _calloc(int count, int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'free')
external void _free(Pointer<Void> pointer);

/// What the library answers to [request], as `package:dartc` asks it.
Future<(Map<String, Object?>, Uint8List)> _ask(
  Map<String, Object?> request,
) async {
  final text = utf8.encode(jsonEncode(request));
  final block = _calloc(1, 3 * sizeOf<UintPtr>() + text.length);
  final answer = block.cast<UintPtr>();
  final bytes = (answer + 3).cast<Uint8>();
  bytes.asTypedList(text.length).setAll(0, text);
  invokeCompiler(bytes, text.length, answer, _libraries);
  // A native export runs its events before it returns.
  while (answer[0] == 0) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  final facts = answer[1], file = answer[2];
  final buffer = _calloc(1, facts + file).cast<Uint8>();
  takeAnswer(answer[0], buffer);
  final given = (
    jsonDecode(utf8.decode(buffer.asTypedList(facts))) as Map<String, Object?>,
    Uint8List.fromList((buffer + facts).asTypedList(file)),
  );
  _free(buffer.cast());
  _free(block);
  return given;
}

void _requests() {
  Map<String, Object?> request(String command, String path) => {
    'command': command,
    'path': path,
    'target': hostTarget!.name,
    'optimize': true,
    'define': <String, String>{},
    'enableAsserts': false,
    'collectsAlways': false,
    'isolatePerThread': false,
    'symbols': false,
    'threads': null,
  };

  test('a program is answered with its bytes', () async {
    final source = _source('void main() => print(3);');
    final (facts, file) = await _ask(request('program', source));
    expect(facts, {'ok': true});
    final program = '${_work.path}/program';
    expect((await _command(['build', source, '-o', program])).code, 0);
    expect(file, File(program).readAsBytesSync());
  });

  test('a library is answered with its header and what linkers need', () async {
    final path = _checkout.resolve('test/assets/add.dart').toFilePath();
    final library = '${_work.path}/add.dll';
    final (facts, file) = await _ask({
      ...request('library', path),
      'target': 'windowsX64',
      'kind': 'shared',
      'name': library,
    });
    expect(facts['ok'], isTrue);
    expect(facts['header'], contains('int64_t add('));
    final built = await _command([
      'build',
      ...[path, '-o', library, '--emit', 'shared', '--target', 'windows-x64'],
    ]);
    expect(built.code, 0);
    expect(file, File(library).readAsBytesSync());
    expect(
      base64Decode(facts['linkedNames'] as String),
      File('${_work.path}/add.lib').readAsBytesSync(),
    );
  });

  test('a command and its problems are answered as data', () async {
    final source = _source("int x = 'a';\nvoid main() {}\n");
    final (failed, none) = await _ask(request('program', source));
    expect(none, isEmpty);
    expect((failed['problems'] as List).single, {
      'path': File(source).resolveSymbolicLinksSync(),
      'line': 1,
      'column': 9,
      'message': isNotEmpty,
      'text': "int x = 'a';",
      'length': 3,
    });
    final (ran, _) = await _ask({
      'command': 'cli',
      'arguments': ['build', source, '--emit=static'],
    });
    expect((ran['ok'], ran['exitCode'], ran['stdout']), (true, 64, ''));
    expect(ran['stderr'], startsWith('Name the library to write'));
  });
}

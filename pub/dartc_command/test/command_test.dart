import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show hostTarget;
import 'package:dartc_command/dartc_command.dart';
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
  group('files', _files);
  group('requests', _requests);
}

void _arguments() {
  test('help is given', () async {
    final help = await _command(['main.dart', '-h']);
    expect((help.code, help.errors), (0, ''));
    expect(help.output, startsWith('Usage: dartc <source.dart> -o <output>'));
  });

  for (final (arguments, told) in [
    (<String>[], 'Usage: '),
    (['a.dart', '-o', 'x', 'b.dart'], 'Usage: '),
    (['a.dart', '-o'], 'Missing value for -o.'),
    (['a.dart', '-o', 'x', '--fast'], 'Unknown option: --fast'),
    (['a.dart', '-o', 'x', '--symbols=1'], 'Unknown option: --symbols=1'),
    (['a.dart', '-o', 'x', '--kind=dll'], 'Unknown kind of output: dll'),
    (['a.dart', '-o', 'x', '--target', 'vax'], 'Unknown target: vax'),
    (['a.dart', '-o', 'x', '-D', 'name'], 'Expected name=value: name'),
    (['a.dart', '-o', 'x', '-Ddart.x=1'], 'Only the compiler tells what'),
    (['a.dart', '-o', 'x', '--parallel=2,1'], 'Invalid --parallel policy'),
    (['a.dart', '-o', 'x', '--header=x.h'], 'Only libraries have headers.'),
    (['a.dart', '-o', 'x', '--asset=a'], 'Expected --asset <id>=<supply>'),
    (
      ['a.dart', '-o', 'x', '--kind=static', '--no-hooks'],
      'are for executables.',
    ),
    (
      ['a.dart', '-o', 'x', '--kind=static', '--install-name=a'],
      'Only macOS shared libraries have an install name.',
    ),
  ]) {
    test('${arguments.join(' ')} is not understood', () async {
      final result = await _command(arguments);
      expect((result.code, result.output), (64, ''));
      expect(result.errors, contains(told));
    });
  }
}

void _files() {
  test('a program knows what its command defines', () async {
    final source = _source('''
const isSet = bool.fromEnvironment('set');
void main() => print(isSet ? 7 : 1);
''');
    final program = '${_work.path}/made/program';
    final built = await _command([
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
      _checkout.resolve('test/assets/add.dart').toFilePath(),
      '--kind=static',
      '--header=${_work.path}/sum.h',
      '-o',
      library,
    ]);
    expect(built, (code: 0, output: '', errors: ''));
    final caller = File('${_work.path}/caller.c')
      ..writeAsStringSync('''
#include <stdio.h>
#include "sum.h"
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
        'main.dart:1:35: Not supported yet: calling an external function',
      ),
    ]) {
      final result = await _command([_source(text), '-o', program.path]);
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
Future<(Map<String, Object?>, Uint8List?)> _ask(
  Map<String, Object?> request,
) async {
  final text = utf8.encode(jsonEncode(request));
  final block = _calloc(1, 4 * sizeOf<UintPtr>() + text.length);
  final answer = block.cast<UintPtr>();
  final bytes = (answer + 4).cast<Uint8>();
  bytes.asTypedList(text.length).setAll(0, text);
  invokeCompiler(bytes, text.length, answer, _libraries);
  // A native export runs its events before it returns.
  while (answer[0] == 0) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  Uint8List? take(int at) {
    if (answer[at] == 0) return null;
    final buffer = Pointer<Uint8>.fromAddress(answer[at]);
    final taken = Uint8List.fromList(buffer.asTypedList(answer[at + 1]));
    _free(buffer.cast());
    return taken;
  }

  final facts = jsonDecode(utf8.decode(take(0)!)) as Map<String, Object?>;
  final file = take(2);
  _free(block);
  return (facts, file);
}

void _requests() {
  Map<String, Object?> request(String command, String path) => {
    'command': command,
    'path': path,
    'target': hostTarget!.name,
    'optimizations': ['simplifyMir'],
    'environment': <String, String>{},
    'checksAssertions': false,
    'collectsAlways': false,
    'namesFunctions': false,
    'parallel': '0',
  };

  test('a program is answered with its bytes', () async {
    final source = _source('void main() => print(3);');
    final (facts, file) = await _ask(request('program', source));
    expect(facts, {'ok': true});
    final program = '${_work.path}/program';
    expect((await _command([source, '-o', program])).code, 0);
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
      ...[path, '-o', library, '--kind', 'shared', '--target', 'windows-x64'],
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
    expect(none, isNull);
    expect((failed['problems'] as List).single, {
      'path': File(source).resolveSymbolicLinksSync(),
      'line': 1,
      'column': 9,
      'message': isNotEmpty,
    });
    final (ran, _) = await _ask({
      'command': 'cli',
      'arguments': [source],
    });
    expect((ran['ok'], ran['exitCode'], ran['stdout']), (true, 64, ''));
    expect(ran['stderr'], startsWith('Usage: '));
  });
}

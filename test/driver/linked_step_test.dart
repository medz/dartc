@TestOn('mac-os')
@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/source.dart' show SdkSources;
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';
import '../support/process.dart';

/// Runs [executable] with standard output on a full nonblocking pipe.
Future<Run> _withFullPipe(String executable, [List<String> args = const []]) =>
    runBounded(
      [executable, ...args],
      workingDirectory: File(executable).parent.path,
      fullStdout: true,
    );

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    for (final simplifies in [false, true]) {
      test(
        'an unloaded prefix fails before its arguments, MIR $simplifies',
        () async {
          final dir = writeSources({
            'deferred.dart': 'int value(int n) => n;',
            'main.dart': '''
import 'deferred.dart' deferred as later;
int argument() { print(7); return 37; }
int read() => later.value(argument());
void main() => print(read());
''',
          });
          final out = '${dir.path}/program';
          final errors = StringBuffer();
          final status = await runCommand(
            [
              '${dir.path}/main.dart',
              '--target=macos-arm64',
              '--experimental-ssa',
              if (!simplifies) '--no-simplify-mir',
              '-o',
              out,
            ],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
          );
          expect(status, 0, reason: '$errors');
          final run = await host.run(out);
          expect(run.code, isPositive);
          expect(run.output, isEmpty);
        },
      );
      test(
        'a closed argument-list program links without legacy code, MIR $simplifies',
        () async {
          final out = '${writeSources({}).path}/program';
          final errors = StringBuffer();
          final code = await runCommand(
            [
              'test/driver/argument_steps.dart',
              '--target=macos-arm64',
              '--experimental-ssa',
              if (!simplifies) '--no-simplify-mir',
              '--symbols',
              '-o',
              out,
            ],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
          );
          expect(code, 0, reason: '$errors');
          for (final args in [
            <String>[],
            ['one', 'two', 'three'],
          ]) {
            final run = await host.run(out, arguments: args);
            expect((run.code, run.output, run.errors), (0, '', ''));
          }
          final codeNames = await Process.run('/usr/bin/nm', ['-j', out]);
          expect(codeNames.exitCode, 0);
          expect(
            (codeNames.stdout as String)
                .trim()
                .split('\n')
                .map((name) => name.replaceFirst(RegExp(r'^ssa\.\d+\.'), '')),
            unorderedEquals([
              'dartc.start',
              'main',
              'step',
              if (!simplifies) ...['print', 'count'],
            ]),
          );
        },
      );
      test(
        'dartc links and runs step with MIR optimization $simplifies',
        () async {
          final out = '${writeSources({}).path}/step';
          final report = StringBuffer();
          final errors = StringBuffer();
          final code = await runCommand(
            [
              'test/driver/linked_step.dart',
              '--target=macos-arm64',
              '--require-ssa',
              '--report-backend',
              if (!simplifies) '--no-simplify-mir',
              '--symbols',
              '-o',
              out,
            ],
            output: report,
            errors: errors,
            sdk: packagedSdkFor,
            executableContract: SsaExecutableContract(
              requiredBodies: {
                (
                  library: _sourceUri('test/driver/linked_step.dart'),
                  name: 'main',
                ),
                (
                  library: _sourceUri('test/driver/integer_steps.dart'),
                  name: 'step',
                ),
                (library: 'dart:core', name: 'print<integer>'),
              },
            ),
          );
          expect(code, 0, reason: '$errors');
          expect('$report', 'backend=ssa target=macos-arm64\n');
          for (final (args, output) in [
            (<String>[], '-1\n'),
            (['one', 'two', 'three'], '2\n'),
          ]) {
            final run = await host.run(out, arguments: args);
            expect((run.code, run.output, run.errors), (0, output, ''));
          }

          if (simplifies) {
            final full = await _withFullPipe(out, ['one', 'two', 'three']);
            expect((full.code, full.output, full.errors), (0, '2\n', ''));
          }
          // Includes import stubs, as in the final stripped executable.
          final sizes = await Process.run('/usr/bin/size', ['-m', out]);
          expect(sizes.exitCode, 0, reason: '${sizes.stderr}');
          expect(
            sizes.stdout,
            contains('Section __text: ${simplifies ? 604 : 884}\n'),
          );
          // The same library also exports identity and callStep to C.
          final disassembly = await Process.run('/usr/bin/otool', [
            '-tvV',
            out,
          ]);
          expect(disassembly.exitCode, 0, reason: '${disassembly.stderr}');
          final asm = disassembly.stdout as String;
          final functions = {
            for (final m in RegExp(
              r'^(ssa\.\d+\.([^:]+)):$',
              multiLine: true,
            ).allMatches(asm))
              m[2]!: m[1]!,
          };
          expect(
            functions.keys,
            unorderedEquals(['main', 'step', 'print<integer>']),
          );
          final beginning = asm.indexOf('${functions['main']}:\n');
          final main = asm.substring(
            beginning,
            asm.indexOf(':\n', beginning + functions['main']!.length + 2),
          );
          expect(main, contains('\tbl\t${functions['step']}\n'));
          expect(main, contains('\tbl\t"${functions['print<integer>']}"\n'));
          expect(asm, isNot(contains('\ndart.')));
        },
        tags: 'smoke',
      );
      _mixedExecutable(host, simplifies);
    }
    test(
      'ordinary calls print both signed limits, embedded zeroes and Unicode',
      () async {
        final out = '${writeSources({}).path}/values';
        writeProgram(
          await compileProgram(
            'test/driver/print_values.dart',
            CompileOptions(
              target: host.target,
              experimentalSsa: true,
              namesFunctions: true,
            ),
          ),
          out,
        );
        final run = await host.run(out, arguments: ['one', 'two', 'three']);
        expect(
          (run.code, run.output, run.errors),
          (
            0,
            '14\n3\n9223372036854775807\n-9223372036854775808\n树\x00🌲\n\nnull\nfalse\n',
            '',
          ),
        );
        final names = await Process.run('/usr/bin/nm', ['-j', out]);
        expect(names.stdout, contains('.observe<string>'));
        expect(names.stdout, isNot(contains('\ndart.')));
      },
    );
    test('a nonblocking stdout preserves short and long UTF-8 lines', () async {
      final prefix = '树' * 170;
      final lines = ['${prefix}a', '${prefix}ab', '${prefix}abc', prefix * 144];
      final dir = writeSources({
        'main.dart':
            'void main() {\n'
            '${lines.map((s) => 'print(${jsonEncode(s)});').join('\n')}\n}',
      });
      final out = '${dir.path}/program';
      writeProgram(
        await compileProgram(
          '${dir.path}/main.dart',
          CompileOptions(target: host.target, experimentalSsa: true),
        ),
        out,
      );
      final run = await _withFullPipe(out);
      expect(
        (run.code, run.output, run.errors),
        (0, '${lines.join('\n')}\n', ''),
      );
    });
    test('a nullable callback setter receives each assigned value', () async {
      final dir = writeSources({
        'main.dart': r'''
set hook(void Function(String)? callback) { print('$callback'); }
void greet(String arg) {}
void main() { hook = null; hook = greet; }
''',
        'direct.dart': """
import 'main.dart' show greet;
void main() { print(null); print(greet); }
""",
      });
      Future<Run> run(String entry) async {
        final out = '${dir.path}/$entry';
        writeProgram(
          await compileProgram(
            '${dir.path}/$entry.dart',
            CompileOptions(target: host.target, experimentalSsa: true),
          ),
          out,
        );
        return host.run(out);
      }

      final direct = await run('direct');
      expect((direct.code, direct.errors), (0, ''));
      expect(await run('main'), direct);
    });
    test(
      'the executable compiles the resolved Dart body of core.print',
      () async {
        final options = CompileOptions(
          target: host.target,
          experimentalSsa: true,
        );
        final sdk = await packagedSdkFor(options);
        final path = '${sdk.root}/lib/core/print.dart';
        const head = 'void print(Object? object) {';
        final source = sdk.files[path]!;
        expect(source, contains(head));
        final changed = SdkSources(
          {
            ...sdk.files,
            path: source.replaceFirst(head, """
void _testOutput(String value) {
  printToConsole('changed');
  printToConsole(value);
}
$head
  printToZone = _testOutput;
"""),
          },
          sdk.names,
          declared: sdk.declared,
        );
        final out = '${writeSources({}).path}/program';
        final errors = StringBuffer();
        final status = await runCommand(
          [
            'test/driver/linked_step.dart',
            '--experimental-ssa',
            '--target=macos-arm64',
            '--symbols',
            '-o',
            out,
          ],
          output: StringBuffer(),
          errors: errors,
          sdk: (_) => changed,
        );
        expect(status, 0, reason: '$errors');
        final run = await host.run(out, arguments: ['one', 'two', 'three']);
        expect((run.code, run.output, run.errors), (0, 'changed\n2\n', ''));
        final names = await Process.run('/usr/bin/nm', ['-j', out]);
        expect(names.stdout, contains('.print<integer>'));
      },
    );
  }
}

String _sourceUri(String path) =>
    Uri.file(File(path).resolveSymbolicLinksSync()).toString();

void _mixedExecutable(Host host, bool simplifies) {
  test('dartc links and runs a mixed executable with MIR optimization $simplifies', () async {
    // The import keeps both SSA bodies callable across the two workers.
    final work = writeSources({
      'twice.dart': 'int twice(int n) => n + n;',
      'main.dart': '''
import 'twice.dart';
int incrementTwice(int n) => twice(n) + 1;
void main(List<String> args) {
  print(incrementTwice(args.length));
  print(args[0]);
}
''',
    });
    final input = '${work.path}/main.dart', out = '${work.path}/program';
    final args = [
      input,
      '--target=macos-arm64',
      '--report-backend',
      if (!simplifies) '--no-simplify-mir',
      '--workers=2',
      '-o',
      out,
    ];
    final rejected = StringBuffer(), refusalOutput = StringBuffer();
    final status = await runCommand(
      [...args, '--require-ssa'],
      output: refusalOutput,
      errors: rejected,
      sdk: packagedSdkFor,
    );
    expect(status, 1);
    expect('$refusalOutput', isEmpty);
    const reason =
        'Not supported yet: the entry point falls outside the SSA executable subset.';
    expect(
      '$rejected',
      '${File(input).resolveSymbolicLinksSync()}:3:6: $reason (this executable requires SSA)\n',
    );
    expect(File(out).existsSync(), isFalse);

    final report = StringBuffer(), errors = StringBuffer();
    final code = await runCommand(
      [...args, '--experimental-ssa'],
      output: report,
      errors: errors,
      sdk: packagedSdkFor,
      executableContract: SsaExecutableContract(
        allowsLegacy: true,
        requiredBodies: {
          (library: _sourceUri(input), name: 'incrementTwice'),
          (library: _sourceUri('${work.path}/twice.dart'), name: 'twice'),
        },
      ),
    );
    expect(code, 0, reason: '$errors');
    expect(
      '$report',
      'backend=mixed target=macos-arm64\n${File(input).resolveSymbolicLinksSync()}:3:6: $reason\n',
    );
    for (final first in ['a', '你好']) {
      final run = await host.run(out, arguments: [first, 'b', 'c']);
      expect((run.code, run.output, run.errors), (0, '7\n$first\n', ''));
    }
  }, tags: 'smoke');
}

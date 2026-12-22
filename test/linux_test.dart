@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  if (!Platform.isLinux) return;
  late final String trace;
  setUpAll(() async {
    await setUpFixtures();
    final work = Directory.systemTemp.createTempSync('dartc-trace-');
    addTearDown(() => work.deleteSync(recursive: true));
    trace = await buildTrace(work.path);
  });

  // Inspect the compiler's file before a surrounding C program supplies
  // its own libc, loader or thread library. The library suite also enters
  // these exports from C through the host linker and through dlopen.
  const constants = 'test/collection/relocated.dart';
  const tokens = 'test/collection/tokens.dart';
  const programs = <String, List<(List<String>, String)>>{
    'test/parallel/shutdown.dart': [
      (['24000000', '24000001', '7'], '1954913424\n7\n'),
    ],
    constants: [
      ([], '105\n'),
      (['leaf'], '72\n'),
    ],
    'test/callbacks/owner.dart': [
      ([], '17\n'),
      (['quiet', 'open'], '17\n'),
    ],
    'test/callbacks/inbox.dart': [
      ([], '23\n'),
      (['quiet', 'open'], '23\n'),
    ],
    'test/collection/handles.dart': [([], '1\n2\n')],
    tokens: [([], '42\n')],
    'test/collection/slots.dart': [
      // Two bytes per activation give n * (n + 1) on return.
      (['66', '64'], '1\n4422\n'),
      (['3', '4097'], '1\n12\n'),
    ],
  };
  for (final (kind, source) in [
    for (final source in programs.keys) ('exe', source),
    for (final kind in ['object', 'static', 'shared'])
      (kind, 'test/library/steps.dart'),
  ]) {
    test('Linux $kind from $source owns its runtime symbols', () async {
      final work = Directory.systemTemp.createTempSync('dartc-elf-');
      addTearDown(() => work.deleteSync(recursive: true));
      final executable = kind == 'exe';
      final file = '${work.path}/program';
      for (final strict in [false, true]) {
        final built = await command([
          source,
          '--kind',
          kind,
          if (executable)
            '--parallel=auto'
          else ...[
            '--header',
            '${work.path}/steps.h',
          ],
          if (strict) '--only-ssa',
          '--report-backend',
          '--symbols',
          '-o',
          file,
        ]);
        expect(built, (
          code: 0,
          output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
          errors: '',
        ));
        final elf = await Process.run(
          'readelf',
          ['-Whlds', file],
          environment: {'LC_ALL': 'C'},
        );
        expect(elf.exitCode, 0, reason: '${elf.stderr}');
        final headers = elf.stdout as String;
        final machine = target == .linuxArm64 ? 'AArch64' : 'X86-64';
        expect(headers, matches(RegExp('Machine:[^\\n]*$machine')));
        expect(headers, contains('Symbol table'));
        expect(headers, isNot(contains('INTERP')));
        expect(headers, isNot(contains('(NEEDED)')));
        // The unnamed null entry is mandatory in every ELF symbol table.
        expect(headers, isNot(matches(RegExp(r'\bUND[ \t]+\S'))));
        if (!executable) {
          await _order(work.path, file);
          continue;
        }
        expect(headers, matches(RegExp(r'GNU_STACK[^\n]+\bRW\b')));
        if (source == constants) expect(headers, contains('GNU_RELRO'));
        if (source == tokens) {
          // The closed handle cannot be used again. Dartc reports StateError.
          expect(await runTestProgram(file, arguments: ['closed']), (
            exitCode: 1,
            stdout: '',
            stderr: 'Unhandled exception:\nStateError\n',
          ));
        }
        for (final (args, output) in programs[source]!) {
          final result = await runTestProgram(file, arguments: args);
          expect(result, (exitCode: 0, stdout: output, stderr: ''));
        }
      }
    });
  }

  for (final (name, entry, value, event) in [
    ('owner', 'next.native0', 17, 'signal'),
    ('inbox', 'receive.native0', 23, 'message'),
  ]) {
    test('a live $name sleeps until a $event without a C host', () async {
      final source = File('test/callbacks/$name.dart').absolute;
      final program = await build(
        source.path,
        options: CompileOptions(target: target, optimizations: {}),
        contract: SsaExecutableContract(
          requiredBodies: {
            for (final fn in ['main', entry])
              (library: source.uri.toString(), name: fn),
          },
        ),
      );
      final result = (await runTestProgram(
        trace,
        arguments: [program, 'hold'],
        environment: {'TEST_OWNER_WAIT': '1'},
      ))!;
      expect(
        (result.exitCode, result.stdout, result.stderr),
        (
          128 + ProcessSignal.sigterm.signalNumber,
          '$value\n',
          'waiting for a $event\n',
        ),
      );
    });
  }

  test(
    'a failed command reaps the worker before leaving the process',
    () async {
      final program = await build(
        'test/parallel/shutdown.dart',
        options: CompileOptions(target: target, parallel: .auto),
      );
      final result = (await runTestProgram(
        trace,
        arguments: [program, '24000000', '24000001', 'bad'],
        environment: {'TEST_CPUS': '2'},
      ))!;
      expect((result.exitCode, result.stdout), (1, '1954913424\n'));
      expect(result.stderr, contains('FormatException'));
      expect(
        LineSplitter.split(result.stderr).where((s) => s.startsWith('joined ')),
        hasLength(1),
      );
    },
  );
}

Future<void> _order(String directory, String file) async {
  final caller = '$directory/check';
  final cc = await Process.run('cc', [
    '-O2',
    '-Wall',
    '-Werror',
    '-iquote',
    directory,
    'test/library/order.c',
    file,
    '-Wl,-rpath,$directory',
    '-pthread',
    '-o',
    caller,
  ]);
  expect(cc.exitCode, 0, reason: '${cc.stderr}');
  for (final name in [
    'unlocked',
    'direct',
    'record',
    'called',
    'step',
    'narrow',
  ]) {
    final result = await Process.run(caller, [name]);
    if (name == 'unlocked') {
      expect(result.exitCode, 86, reason: '${result.stderr}');
      expect(result.stderr, contains('returned with owner suspended'));
    } else {
      expect(
        (result.exitCode, result.stdout),
        (0, '$name 5151 5\n'),
        reason: '${result.stderr}',
      );
    }
  }
}

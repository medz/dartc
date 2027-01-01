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
    final work = Directory.systemTemp.createTempSync('dartc-trace-');
    addTearDown(() => work.deleteSync(recursive: true));
    trace = await buildTrace(work.path);
  });

  // Inspect the compiler's file before a surrounding C program supplies
  // its own libc, loader or thread library. The library suite also enters
  // these exports from C through the host linker and through dlopen.
  const constants = 'test/collection/relocated.dart';
  const programs = <String, List<(List<String>, String)>>{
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
    'test/callbacks/systems.dart': [([], 'true\n')],
    'test/callbacks/joined.dart': [([], '5\ntrue\n')],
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
      final built = await command([
        'build',
        source,
        '--emit',
        kind,
        if (!executable) ...['--header', '${work.path}/steps.h'],
        '--symbols',
        '-o',
        file,
      ]);
      expect(built, (code: 0, output: '', errors: ''));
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
        return;
      }
      expect(headers, matches(RegExp(r'GNU_STACK[^\n]+\bRW\b')));
      if (source == constants) expect(headers, contains('GNU_RELRO'));
      expect(headers, isNot(contains('elsewhere')));
      for (final (args, output) in programs[source]!) {
        final result = await runTestProgram(file, arguments: args);
        expect(result, (exitCode: 0, stdout: output, stderr: ''));
      }
    });
  }

  for (final (name, value) in [('owner', 17), ('inbox', 23)]) {
    test('a live $name sleeps without a C host', () async {
      final source = File('test/callbacks/$name.dart').absolute;
      final program = await build(
        source.path,
        options: CompileOptions(target: target, optimize: false),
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
          'waiting for an event\n',
        ),
      );
    });
  }

  // The same zone by its rule and by its file.
  test('a program tells the local time across changes of its clock', () async {
    final program = await build('test/time/zones.dart');
    final output = File('test/time/zones.out').readAsStringSync();
    for (final zone in ['CET-1CEST,M3.5.0,M10.5.0/3', 'Europe/Berlin']) {
      final result = await runTestProgram(program, environment: {'TZ': zone});
      if (result != null) {
        expect(result, (exitCode: 0, stdout: output, stderr: ''), reason: zone);
      }
    }
  });

  // Linux refuses a mapping larger than its memory and swap space, unless the
  // program does without the promise that all of it can be used.
  test('a heap asks for no more memory than a small machine has', () async {
    final program = await build('test/isolates/reserved.dart');
    await expectRuns(program, output: 'true\ntrue\n');
    final limited = await Process.run('sh', [
      '-c',
      r'ulimit -v 4000000 && exec "$0"',
      program,
    ]);
    expect(
      (limited.exitCode, limited.stdout, limited.stderr),
      (1, '', 'No memory for the heap.\n'),
    );
  });

  test('a crash writes what a heap holds and not what it reserves', () async {
    final program = await build('test/isolates/dumped.dart');
    await expectRuns(program, output: 'true\ntrue\n');
  });

  test('a crash writes the whole array of a program with only one', () async {
    final program = await build('test/collection/longer_arrays.dart');
    final process = await Process.start(program, const []);
    addTearDown(process.kill);
    final lines = process.stdout.transform(utf8.decoder);
    await lines.transform(const LineSplitter()).take(2).drain<void>();
    final maps = File('/proc/${process.pid}/smaps').readAsStringSync();
    // The kernel leaves out the maps with the flag dd.
    final sizes = [
      for (final map in maps.split(RegExp(r'^(?=[0-9a-f]+-)', multiLine: true)))
        if (RegExp(r'^Size: +(\d+)', multiLine: true).firstMatch(map)
            case final size? when !map.contains(' dd'))
          int.parse(size[1]!),
    ];
    expect(sizes, contains(inInclusiveRange(170003 >> 10, 400)));
  });

  test(
    'a failed command reaps the worker before leaving the process',
    () async {
      final program = await build('test/parallel/shutdown.dart');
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

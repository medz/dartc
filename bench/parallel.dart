/// Compare generated modes with the same compiler and host.
/// Usage: dart run bench/parallel.dart dartc [embedded-main.dart [old-dartc [rounds [builder base-root]]]]
library;

import 'dart:io';
import 'dart:math';

import 'answers.dart';
import 'compare.dart'
    show
        benchOrder,
        compareExecutables,
        peakBytes,
        recordMeasurement,
        textBytes;

void main(List<String> arguments) {
  final compiler = File(arguments.first).absolute.path;
  final previous = arguments.elementAtOrNull(2);
  final compareNative =
      previous != null &&
      (_run(previous, ['--help']).stdout as String).contains('--parallel');
  final scratch = Directory.systemTemp.createTempSync('dartc-parallel-');
  try {
    String build(String name, String? policy, {String? before}) {
      final label = before == null ? policy ?? 'serial' : 'previous';
      final exe = '${scratch.path}/$name-$label';
      final result = _run(before ?? compiler, [
        'test/parallel/$name.dart',
        if (name != 'transfer' && before == null) '--only-ssa',
        '--report-backend',
        if (policy != null) '--parallel=$policy',
        '-o',
        exe,
      ]);
      final report = (result.stdout as String).split('\n').first;
      // Earlier compilers can report ownership even when their flags differ.
      if (name != 'transfer' && !report.startsWith('backend=ssa ')) {
        throw StateError('$name $label: $report');
      }
      print('$name $label `$report`');
      return exe;
    }

    final probe = buildProbe(scratch);
    final serial = build('pair', null), parallel = build('pair', 'auto');
    final fixed = build('pair', '1,none');
    final prior = compareNative
        ? build('pair', 'auto', before: previous)
        : null;
    observeBatch(parallel, probe, 'auto');
    observeBatch(fixed, probe, 'one helper');
    if (Platform.isLinux) _oneCpu(fixed, probe);
    final group = build('group', null), many = build('group', 'auto');
    final batches = build('batches', null), seeded = build('batches', 'auto');
    final copy = build('transfer', null), ranges = build('transfer', 'auto');
    print('');
    print('| Program | File | Text | Time | Spread | Peak RSS | Gain |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    _pairs(scratch, serial, parallel, fixed, prior);
    compareExecutables(
      'alternating',
      batches,
      seeded,
      [],
      ExpectedOutput('-7041138326721916728\n'),
      scratch,
    );
    compareExecutables(
      '14 calls',
      group,
      many,
      [],
      ExpectedOutput('2659896744639301415\n'),
      scratch,
    );
    final copied = ExpectedOutput('4\n');
    compareExecutables('copy', copy, ranges, [], copied, scratch);
    compareExecutables('overlap', copy, ranges, ['alias'], copied, scratch);
    if (arguments.length > 1) {
      _compilerRuns(arguments, scratch, probe, compiler, compareNative);
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

void _compilerRuns(
  List<String> args,
  Directory scratch,
  String probe,
  String compiler,
  bool native,
) {
  final previous = args.elementAtOrNull(2);
  final rounds = int.parse(args.elementAtOrNull(3) ?? '1');
  _selfBuild(compiler, args[1], scratch, probe, previous, native, rounds);
  if (args case [_, _, final old, _, final builder, final base]) {
    _selfHosts(builder, old, compiler, base, scratch, rounds);
  }
}

void _pairs(
  Directory scratch,
  String serial,
  String parallel,
  String fixed,
  String? prior,
) {
  for (final (name, args, n, m, times) in [
    ('small', 2, 100, 100, 1),
    ('uneven', 1, 60000000, 100, 1),
    ('large', 0, 60000000, 60000000, 1),
    for (final k in [1, 4, 8, 10, 12, 14, 16, 20, 24, 40])
      ('${k * 25}k x160', k + 2, k * 25000, k * 25000, 160),
  ]) {
    final sum = (_squares(n) + _squares(m + 1)) * BigInt.from(times);
    final input = List.filled(args, 'x'),
        output = ExpectedOutput('${sum.toSigned(64)}\n');
    compareExecutables(name, serial, parallel, input, output, scratch);
    if (prior != null) {
      compareExecutables(
        'previous $name',
        prior,
        parallel,
        input,
        output,
        scratch,
      );
    }
    if (args == 0 || args == 12) {
      compareExecutables('$name fixed', serial, fixed, input, output, scratch);
    }
  }
}

BigInt _squares(int n) =>
    BigInt.from(n) *
    BigInt.from(n + 1) *
    BigInt.from(n * 2 + 1) ~/
    BigInt.from(6);

String buildProbe(Directory scratch) {
  final probe = '${scratch.path}/observe.${Platform.isMacOS ? 'dylib' : 'so'}';
  _run('cc', [
    if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
    'test/parallel/observe.c',
    if (Platform.isLinux) ...['-ldl', '-pthread'],
    '-o',
    probe,
  ]);
  return probe;
}

Map<String, String> _inject(String probe) => {
  Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': probe,
};

List<(int, int, int)> _samples(ProcessResult run) => [
  for (final line in (run.stderr as String).split('\n'))
    if (line.split(' ') case ['joined', final owner, final worker, final wall])
      (int.parse(owner), int.parse(worker), int.parse(wall)),
];

/// One batch, joined in reverse creation order. Count the owner once.
/// CPU beyond wall time requires simultaneous execution. With P threads
/// at most P - 1 ns of excess CPU can accrue in one ns of overlap.
int observeBatch(
  String binary,
  String probe,
  String name, {
  List<String> args = const [],
  String? expected,
  bool serial = false,
}) {
  final run = _run(binary, args, _inject(probe));
  if (expected != null && run.stdout != expected) throw StateError(name);
  final samples = _samples(run);
  recordMeasurement('joins', name, {
    'serial': serial,
    'nanoseconds': [
      for (final (owner, worker, wall) in samples)
        {'owner': owner, 'worker': worker, 'wall': wall},
    ],
  });
  if (serial) {
    if (run.stderr != '') throw StateError('$name: ${run.stderr}');
    print('$name stayed on the owner.');
    return 0;
  }
  if (samples.isEmpty) {
    print('$name ran serially at the sampled pressure.');
    return 0;
  }
  final (caller, _, wall) = samples.last;
  final workers = samples.fold<int>(0, (n, s) => n + s.$2);
  final overlap = max(0, caller + workers - wall) ~/ samples.length;
  print(
    '$name used ${samples.length} helpers. Caller $caller ns, '
    'workers $workers ns, elapsed $wall ns, overlap at least $overlap ns.',
  );
  return overlap;
}

/// Demonstrate concurrency with the entire program confined to one CPU.
/// Do not infer simultaneous CPU time from the existence of two threads.
void _oneCpu(String binary, String probe) {
  final allowed = File('/proc/self/status')
      .readAsLinesSync()
      .firstWhere((line) => line.startsWith('Cpus_allowed_list:'));
  final cpu = RegExp(r'\d+').firstMatch(allowed)![0]!;
  final run = _run('taskset', ['-c', cpu, binary], _inject(probe));
  if (run.stdout != '4722960623380085505\n' || _samples(run).length != 1) {
    throw StateError('Did not finish on one CPU.');
  }
  print('The caller and one helper also ran on Linux CPU $cpu alone.');
}

/// Compile the same entry with the same settings. Only the program doing
/// the compilation changes. Probe the generated worker in a separate run.
void _selfBuild(
  String compiler,
  String source,
  Directory scratch,
  String probe,
  String? previous,
  bool native,
  int rounds,
) {
  if (rounds < 1) throw ArgumentError.value(rounds, 'rounds');
  print('\n## Compiler self-builds\n');
  final serial = '${scratch.path}/compiler-serial';
  final automatic = '${scratch.path}/compiler-auto';
  final observed = '${scratch.path}/observed';
  final common = [source, '--symbols', '--report-backend'];
  _run(compiler, [...common, '--parallel=0', '-o', serial]);
  _measure('Serial compiler', serial, [
    ...common,
    '--parallel',
    '-o',
    automatic,
  ]);
  _buildSeries(
    'same-entry',
    scratch,
    rounds,
    before: previous == null
        ? null
        : (
            exe: previous,
            args: [...common, native ? '--parallel' : '--workers=2', '-o'],
            expected: null,
          ),
    after: (
      exe: automatic,
      args: [...common, '--parallel', '-o'],
      expected: automatic,
    ),
  );
  final symbol = (_run('nm', [automatic]).stdout as String)
      .split('\n')
      .singleWhere((s) => s.endsWith(' dartc:runtime.worker'));
  final address = int.parse(symbol.split(' ').first, radix: 16);
  final offset = address - (Platform.isMacOS ? 0x100000000 : 0);
  final run = _run(
    automatic,
    [...common, '--parallel', '-o', observed],
    {..._inject(probe), 'PROBE_ENTRY': offset.toRadixString(16)},
  );
  _run('cmp', [automatic, observed]);
  final samples = _samples(run);
  if (samples.isEmpty) throw StateError('No generated worker joined.');
  final cpu = samples.fold<int>(0, (n, s) => n + s.$2);
  final hash = (_run('shasum', ['-a', '256', automatic]).stdout as String)
      .split(' ')
      .first;
  print(
    'The three outputs match. SHA-256 `$hash`. '
    'Observed ${samples.length} native joins and $cpu ns of worker CPU.',
  );
}

/// Each compiler rebuilds its own sources with the same build driver.
/// The identical baseline arm controls for run order and thermal drift.
void _selfHosts(
  String builder,
  String previous,
  String compiler,
  String base,
  Directory scratch,
  int rounds,
) {
  print('\n## Self-hosting from each revision\n');
  _Build revision(String root, String compiler) => (
    exe: builder,
    args: [
      '--checkout=${Directory(root).absolute.path}',
      '--with=${File(compiler).absolute.path}',
    ],
    expected: compiler,
  );

  _buildSeries(
    'self',
    scratch,
    rounds,
    before: revision(base, previous),
    after: revision(Directory.current.path, compiler),
  );
}

typedef _Build = ({String exe, List<String> args, String? expected});

/// Each series warms all arms, then rotates both orders of every pair.
/// The previous compiler's output for a new entry is pinned at warmup.
void _buildSeries(
  String kind,
  Directory scratch,
  int rounds, {
  required _Build? before,
  required _Build after,
}) {
  final arms = [
    if (before != null) ('before', before),
    ('after', after),
    if (before != null) ('control', before),
  ];
  final baseline = '${scratch.path}/$kind-baseline';
  for (var round = -1; round < rounds; round++) {
    final order = benchOrder(round < 0 ? 0 : round, arms.length);
    for (final (position, id) in order.indexed) {
      final (name, build) = arms[id];
      final output = '${scratch.path}/$kind-$id';
      final report = _measure('$round $name', build.exe, [
        ...build.args,
        output,
      ]);
      if (round < 0 && name == 'before' && build.expected == null) {
        File(output).renameSync(baseline);
      } else {
        _run('cmp', [build.expected ?? baseline, output]);
      }
      if (round >= 0) {
        recordMeasurement(kind, name, {
          'round': round,
          'position': position,
          'textBytes': textBytes(output),
          'fileBytes': File(output).lengthSync(),
          'rssBytes': report.rss,
          'nanoseconds': report.elapsed * 1000,
          'tool': report.summary,
        });
      }
    }
  }
}

({int elapsed, int rss, String summary}) _measure(
  String label,
  String exe,
  List<String> args,
) {
  final watch = Stopwatch()..start();
  final result = _run('/usr/bin/time', [
    Platform.isMacOS ? '-l' : '-v',
    exe,
    ...args,
  ]);
  watch.stop();
  final rss = peakBytes(result.stderr as String);
  final report = (result.stdout as String).trim().split('\n').last;
  print(
    '- $label took ${(watch.elapsedMicroseconds / 1e6).toStringAsFixed(2)} s, '
    '${(rss / (1 << 20)).toStringAsFixed(1)} MiB peak RSS, '
    '${File(args.last).lengthSync()} bytes, `$report`.',
  );
  return (elapsed: watch.elapsedMicroseconds, rss: rss, summary: report);
}

ProcessResult _run(
  String command,
  List<String> args, [
  Map<String, String>? env,
]) {
  final result = Process.runSync(command, args, environment: env);
  if (result.exitCode != 0) throw StateError('$command: ${result.stderr}');
  return result;
}

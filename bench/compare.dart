/// Compares two commits as the codegen performance skill asks: what
/// `tool/build.dart` tells for each, and the bytes, time and peak memory of
/// every program in `bench/programs`, timed alternately against the earlier
/// commit run against itself as a control. With `--conformance` it also runs
/// co19 for both and lists every test whose result changed.
///
/// Usage: `dart run bench/compare.dart --with=/path/to/dartc before [after] [--runs=11]
/// [--conformance] [-- dartc options]`. The commits default to HEAD for
/// after; changes not committed are not measured. Each commit keeps its
/// worktree and build in `.dart_tool/compare` for the next comparison.
///
/// With --references, compare a linked program with independently built C
/// and assembly controls. See bench/README.md for the common caller contract.
library;

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'format.dart';
import 'programs.dart';

part 'references.dart';

const _usage =
    'Usage: dart run bench/compare.dart --with=<seed> <before> [after] [--runs=<n>] '
    '[--conformance] [-- <dartc options>]\n'
    '       dart run bench/compare.dart --references <before> <notes.md>\n'
    '       dart run bench/compare.dart --references <before> <program> <c> '
    '<assembly> <expected-output> [arguments] [-- <dartc options>]';

typedef _Side = ({String name, String commit, String root, String dartc});

Future<void> main(List<String> arguments) async {
  final split = arguments.indexOf('--');
  final own = split < 0 ? arguments : arguments.sublist(0, split);
  final options = split < 0 ? <String>[] : arguments.sublist(split + 1);
  if (own.firstOrNull == '--references') {
    requireCommittedSources(_repository());
    _referenceCommand(own, split, options);
    return;
  }
  final commits = [
    for (final a in own)
      if (!a.startsWith('--')) a,
  ];
  final runs = [
    for (final a in own)
      if (a.startsWith('--runs=')) int.parse(a.substring('--runs='.length)),
  ];
  final seeds = [
    for (final a in own)
      if (a.startsWith('--with=')) a.substring('--with='.length),
  ];
  final conformance = own.contains('--conformance');
  if (commits.isEmpty ||
      commits.length > 2 ||
      runs.length > 1 ||
      runs.any((n) => n < 1) ||
      seeds.length != 1 ||
      seeds.single.isEmpty ||
      commits.length + runs.length + 1 + (conformance ? 1 : 0) != own.length) {
    stderr.writeln(_usage);
    exit(64);
  }
  final seed = File(seeds.single).absolute;
  if (!seed.existsSync()) {
    stderr.writeln('Seed dartc not found: ${seed.path}');
    exit(64);
  }
  final repository = _repository();
  requireCommittedSources(repository);
  final scratch = Directory('$repository/.dart_tool')
      .createTempSync('compare-');
  try {
    final bootstrap = _Bootstrap(repository, seed.path, scratch);
    final before = _side('before', commits.first, bootstrap);
    final after = _side(
      'after',
      commits.length == 2 ? commits[1] : 'HEAD',
      bootstrap,
    );
    _programs(before, after, options, runs.firstOrNull ?? 11, scratch);
    if (conformance) await _conformance(before, after);
    _receipt(before.commit, after.commit, options);
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

void requireCommittedSources(String repository) {
  final changes =
      _run('git', [
            'status',
            '--porcelain',
            '--untracked-files=all',
            '--',
            'tool',
            'src',
            'pub',
            'patches',
            'pubspec.yaml',
          ], repository).stdout
          as String;
  if (changes.isNotEmpty) {
    stderr.writeln(
      'Commit changes to the build driver and its sources before comparing.',
    );
    exit(64);
  }
}

void _receipt(
  String before,
  String after,
  List<String> options, [
  Map<String, Object> evidence = const {},
]) {
  final block = const JsonEncoder.withIndent('  ').convert({
    'before': before,
    'after': after,
    'target': _target(),
    'options': options,
    ...evidence,
  });
  print('\n```dartc-benchmark\n$block\n```');
}

/// All four programs share the same arguments and output oracle. A second
/// copy of C measures run-to-run noise in the same rotation.
Map<String, double> compareReferences(
  String base,
  String program,
  String c,
  String assembly,
  String oracle, {
  List<String> arguments = const [],
  required List<String> options,
  String? nativeTimer,
}) {
  String revision(String ref) =>
      (_run('git', [
                'rev-parse',
                '--verify',
                '--end-of-options',
                '$ref^{commit}',
              ], _repository()).stdout
              as String)
          .trim();
  final before = revision(base), after = revision('HEAD');
  final expected = File(oracle).readAsStringSync();
  final scratch = Directory.systemTemp.createTempSync('dartc-references-');
  try {
    final paths = [
      File(c).absolute.path,
      File(program).absolute.path,
      File(assembly).absolute.path,
      File(c).copySync('${scratch.path}/control').path,
    ];
    final samples = _time(paths, arguments, expected, 11, nativeTimer);
    const names = ['c', 'dartc', 'assembly', 'control'];
    print('| Program | File | Text | Time | Spread | Peak RSS | vs C |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    for (final (i, name) in names.indexed) {
      _row(
        name,
        paths[i],
        samples[i],
        i == 0 || i == 3 ? '' : _verdict(samples[0], samples[i], samples[3]),
      );
    }
    final times = {
      for (final (i, name) in names.indexed) name: samples[i].median,
    };
    _receipt(before, after, options, {
      'program': File(program).uri.pathSegments.last,
      'microseconds': times,
    });
    return times;
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

String _repository() =>
    File.fromUri(Platform.script).parent.parent.absolute.path;

/// The same native build tool and seed build both revisions.
final class _Bootstrap(
  final String repository,
  final String seed,
  final Directory scratch,
) {
  // Changes to the driver's dependencies must not reuse old compiler builds.
  late final String key = [
    (_run('git', ['rev-parse', 'HEAD^{tree}'], repository).stdout as String)
        .trim(),
    for (final path in [seed, 'pubspec.lock'])
      (_run('git', ['hash-object', path], repository).stdout as String).trim(),
  ].join('-');

  late final String executable = _build();

  String _build() {
    final output = '${scratch.path}/dartc-build';
    _run(seed, ['tool/build.dart', '-o', output], repository);
    return output;
  }
}

/// A checkout of [revision] in its own worktree, with dartc built by itself.
_Side _side(String name, String revision, _Bootstrap bootstrap) {
  final repository = bootstrap.repository;
  final commit =
      (_run('git', ['rev-parse', '$revision^{commit}'], repository).stdout
              as String)
          .trim();
  final root = '$repository/.dart_tool/compare/$commit';
  if (!Directory(root).existsSync()) {
    _run('git', ['worktree', 'add', '--detach', root, commit], repository);
  }
  final dartc = '$root/build/dartc-${bootstrap.key}';
  if (!File(dartc).existsSync()) {
    _run('dart', ['pub', 'get'], root);
    _run('dart', ['run', 'patchwork', 'apply', 'analyzer'], root);
    final driver = bootstrap.executable;
    final watch = Stopwatch()..start();
    final built = _run(driver, [
      '--checkout=$root',
      '--with=${bootstrap.seed}',
      dartc,
    ], repository);
    stdout.write('$name ${commit.substring(0, 12)}: ${built.stdout}');
    stdout.writeln('  built in ${formatTime(watch.elapsedMicroseconds)}');
  }
  print(
    '$name ${commit.substring(0, 12)}: build/${File(dartc).uri.pathSegments.last} has '
    '${File(dartc).lengthSync()} bytes',
  );
  return (name: name, commit: commit, root: root, dartc: dartc);
}

/// Builds and times every program in this checkout's `bench/programs`.
void _programs(
  _Side before,
  _Side after,
  List<String> options,
  int runs,
  Directory scratch,
) {
  print('\n| Program | File | Text | Time | Spread | Peak RSS | Gain |');
  print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
  for (final program in benchPrograms(
    Uri.directory('${_repository()}/bench/programs'),
  )) {
    final source = File.fromUri(program.uri).path;
    final expected =
        _run('dart', ['run', source, ...program.arguments], scratch.path).stdout
            as String;
    final built = <String, String?>{};
    for (final side in [before, after]) {
      final out = '${scratch.path}/${program.name}-${side.name}';
      final result = Process.runSync(side.dartc, [
        ...options,
        source,
        '-o',
        out,
      ]);
      built[side.name] = result.exitCode == 0 ? out : null;
      if (result.exitCode != 0) {
        print(
          '| ${program.name} | ${side.name}: '
          '${_first(result).replaceFirst('$source:', '')} | | | | | |',
        );
      }
    }
    final a = built['before'], b = built['after'];
    if (a == null || b == null) continue;
    compareExecutables(
      program.name,
      a,
      b,
      program.arguments,
      expected,
      scratch,
      runs: runs,
    );
  }
}

/// Use the same rotating control, output check and spread for comparisons
/// between revisions and between two modes of one compiler.
void compareExecutables(
  String name,
  String before,
  String after,
  List<String> arguments,
  String expected,
  Directory scratch, {
  int runs = 11,
  String? nativeTimer,
}) {
  if (_same(before, after)) {
    if (_run(before, arguments, null).stdout != expected) {
      throw StateError('$name printed something else.');
    }
    print(
      '| $name | ${File(before).lengthSync()} | ${_text(before)} | '
      '| | | same bytes |',
    );
    return;
  }
  final control = File(before).copySync('${scratch.path}/$name-control');
  final samples = _time(
    [before, after, control.path],
    arguments,
    expected,
    runs,
    nativeTimer,
  );
  _report(name, before, after, samples);
}

/// Runs each executable once, then [runs] times, rotating which goes first,
/// and checks that each prints [expected].
List<_Sample> _time(
  List<String> executables,
  List<String> arguments,
  String expected,
  int runs,
  String? nativeTimer,
) {
  final micros = [for (final _ in executables) <int>[]];
  final rss = [for (final _ in executables) 0];
  // The first launch of a new executable also pays for checking its
  // signature, so it is not timed.
  for (final executable in executables) {
    if (_run(executable, arguments, null).stdout != expected) {
      throw StateError('$executable printed something else.');
    }
  }
  for (var round = 0; round < runs; round++) {
    for (var k = 0; k < executables.length; k++) {
      final i = (round + k) % executables.length;
      final watch = Stopwatch()..start();
      final result = _run(nativeTimer ?? '/usr/bin/time', [
        if (nativeTimer == null) Platform.isMacOS ? '-l' : '-v',
        executables[i],
        ...arguments,
      ], null);
      final elapsed = watch.elapsedMicroseconds;
      if (result.stdout != expected) {
        throw StateError('${executables[i]} printed something else.');
      }
      final report = result.stderr as String;
      final (duration, peak) = nativeTimer == null
          ? (elapsed, peakBytes(report))
          : _nativeSample(report);
      micros[i].add(duration);
      if (peak > rss[i]) rss[i] = peak;
    }
  }
  return [
    for (var i = 0; i < executables.length; i++)
      _Sample(micros[i]..sort(), rss[i]),
  ];
}

/// The caller's clock measures fork through wait4, in nanoseconds,
/// and reports the child's peak resident bytes.
(int, int) _nativeSample(String report) {
  // The child may also report diagnostics on stderr.
  final sample = RegExp(r'\ndartc-time (\d+) (\d+)\n$').firstMatch(report)!;
  return ((int.parse(sample[1]!) / 1000).round(), int.parse(sample[2]!));
}

final class _Sample(final List<int> micros, final int rss) {
  double get median =>
      (micros[(micros.length - 1) ~/ 2] + micros[micros.length ~/ 2]) / 2;

  int get spread => micros.length < 4
      ? micros.last - micros.first
      : micros[micros.length - 2] - micros[1];
}

/// Peak resident bytes from `/usr/bin/time`: bytes on macOS, KiB on Linux.
int peakBytes(String report) => Platform.isMacOS
    ? int.parse(
        RegExp(r'(\d+)\s+maximum resident set size').firstMatch(report)![1]!,
      )
    : int.parse(
            RegExp(r'Maximum resident set size \(kbytes\): (\d+)')
                .firstMatch(report)![1]!,
          ) *
          1024;

/// One row each for before and after. A gain counts only when it exceeds the
/// control's apparent gain by twice the widest spread of the three, as the
/// skill asks.
void _report(String name, String before, String after, List<_Sample> samples) {
  final [b, a, c] = samples;
  _row('$name before', before, b, '');
  _row('$name after', after, a, _verdict(b, a, c));
}

String _verdict(_Sample b, _Sample a, _Sample c) {
  final base = b.median;
  final gain = (base - a.median) / base;
  final widest = max(max(b.spread, a.spread), c.spread);
  final noise = ((base - c.median) / base).abs() + 2 * widest / base;
  return gain > noise
      ? 'faster ${(gain * 100).toStringAsFixed(1)}%'
      : gain < -noise
      ? 'slower ${(-gain * 100).toStringAsFixed(1)}%'
      : 'inconclusive';
}

void _row(String name, String file, _Sample sample, String verdict) {
  print(
    '| $name | ${File(file).lengthSync()} | ${_text(file)} | '
    '${formatTime(sample.median)} | ${formatTime(sample.spread)} | '
    '${formatBytes(sample.rss)} | $verdict |',
  );
}

/// Whether two executables have the same bytes, which need no timing.
bool _same(String a, String b) {
  final x = File(a).readAsBytesSync(), y = File(b).readAsBytesSync();
  if (x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

/// The bytes of the executable's code section.
int _text(String file) {
  final report =
      _run('size', [if (Platform.isMacOS) '-m' else '-A', file], null).stdout
          as String;
  final match = RegExp(
    Platform.isMacOS ? r'Section __text: (\d+)' : r'^\.text\s+(\d+)',
    multiLine: true,
  ).firstMatch(report)!;
  return int.parse(match[1]!);
}

/// Runs co19 for both sides, each in as many shards as half the processors,
/// and lists the tests whose result differs. A shard that cannot load the
/// suite stops the comparison.
Future<void> _conformance(_Side before, _Side after) async {
  final shards = (Platform.numberOfProcessors ~/ 2).clamp(1, 64);
  Future<Map<String, String>> results(_Side side) async {
    _run('git', [
      'submodule',
      'update',
      '--init',
      'third_party/co19',
    ], side.root);
    final runs = await Future.wait([
      for (var i = 0; i < shards; i++)
        Process.run('dart', [
          'test',
          '-P',
          'conformance',
          '--total-shards',
          '$shards',
          '--shard-index',
          '$i',
          '-r',
          'json',
        ], workingDirectory: side.root),
    ]);
    for (final run in runs) {
      // Failing tests exit with 1; anything else means the run itself failed.
      if (run.exitCode > 1) {
        throw StateError('co19 for ${side.name} exited with ${run.exitCode}.');
      }
    }
    return {for (final run in runs) ..._outcomes(run.stdout as String)};
  }

  final [b, a] = await Future.wait([results(before), results(after)]);
  String count(Map<String, String> r) => [
    for (final k in ['success', 'failure', 'error', 'skip'])
      '${r.values.where((v) => v == k).length} $k',
  ].join(', ');
  print('\nco19 before: ${count(b)}\nco19 after: ${count(a)}');
  for (final name in {...b.keys, ...a.keys}.toList()..sort()) {
    if (b[name] != a[name]) print('${b[name]} -> ${a[name]}: $name');
  }
}

/// The result of each test in a JSON reporter's output. A suite that fails to
/// load is an error, not a test that changed.
Map<String, String> _outcomes(String json) {
  final names = <int, String>{}, outcomes = <String, String>{};
  for (final line in LineSplitter.split(json)) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map<String, Object?>;
    switch (event['type']) {
      case 'testStart':
        final test = event['test'] as Map<String, Object?>;
        names[test['id'] as int] = test['name'] as String;
      case 'testDone':
        final name = names[event['testID'] as int]!;
        if (name.startsWith('loading ') && event['result'] != 'success') {
          throw StateError('co19 could not load: $name');
        }
        if (event['hidden'] == true) continue;
        outcomes[name] = event['skipped'] == true
            ? 'skip'
            : event['result'] as String;
    }
  }
  return outcomes;
}

String _target() => switch (Abi.current()) {
  Abi.macosArm64 => 'macos-arm64',
  Abi.linuxArm64 => 'linux-arm64',
  Abi.linuxX64 => 'linux-x64',
  final abi => throw UnsupportedError('No native benchmark target for $abi.'),
};

String _first(ProcessResult result) =>
    '${result.stderr}${result.stdout}'.trim().split('\n').first;

ProcessResult _run(String command, List<String> arguments, String? directory) {
  final result = Process.runSync(
    command,
    arguments,
    workingDirectory: directory,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
  return result;
}

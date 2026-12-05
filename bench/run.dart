import 'dart:io';
import 'dart:isolate';

import 'format.dart';

typedef _Program = ({String name, File entry, List<String> args});

final class _Build(final String compiler, final File executable) {
  final micros = <int>[];
  final rss = <int>[];
}

void main(List<String> args) {
  if (args.length > 1) {
    stderr.writeln('Usage: dart run run.dart [path-to-dartc]');
    exitCode = 64;
    return;
  }
  final bench = File.fromUri(Platform.script).parent.uri;
  final dartc = args.isEmpty
      ? bench.resolve('../build/dartc').toFilePath()
      : File(args.single).absolute.path;
  final cache = Directory.fromUri(bench.resolve('.dart_tool/'))..createSync();
  final scratch = cache.createTempSync('bench-');
  try {
    print('| Program | Compiler | Size | Peak RSS | Time |');
    print('| --- | --- | ---: | ---: | ---: |');
    for (final program in _programs(bench, scratch)) {
      _compare(program, dartc, scratch);
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

List<_Program> _programs(Uri bench, Directory scratch) {
  Uri rootOf(String name) =>
      Isolate.resolvePackageUriSync(Uri.parse('package:$name/$name.dart'))!
          .resolve('../');

  final style = rootOf('dart_style'), markdown = rootOf('markdown');
  final sources =
      Directory.fromUri(style.resolve('lib/'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.path)
          .toList()
        ..sort();
  // Compile the original CLI entry points against the workspace packages.
  File cli(Uri source) =>
      File.fromUri(source)
          .copySync(scratch.uri.resolve(source.pathSegments.last).toFilePath());
  _Program small(String name, [List<String> args = const []]) => (
    name: name,
    entry: File.fromUri(bench.resolve('programs/$name.dart')),
    args: args,
  );
  return [
    (
      name: 'dart_style',
      entry: cli(style.resolve('bin/format.dart')),
      args: [
        '--output=show',
        '--summary=none',
        '--language-version=3.14',
        ...sources,
      ],
    ),
    (
      name: 'markdown',
      entry: cli(markdown.resolve('bin/markdown.dart')),
      args: [
        '--extension-set',
        'GitHubWeb',
        style.resolve('CHANGELOG.md').toFilePath(),
      ],
    ),
    small('sieve'),
    small('trees'),
    small('sum', ['37']),
    small('record_sum', ['37']),
  ];
}

void _compare(_Program program, String dartc, Directory scratch) {
  File output(String compiler) {
    final file = File.fromUri(
      scratch.uri.resolve('${program.name}/$compiler/app'),
    );
    file.parent.createSync(recursive: true);
    return file;
  }

  final builds = [
    _Build('dartc', output('dartc')),
    _Build('Dart SDK', output('sdk')),
  ];
  final input = program.entry.path;
  _run(dartc, [input, '-o', builds.first.executable.path]);
  _run(Platform.resolvedExecutable, [
    'compile',
    'exe',
    input,
    '-o',
    builds.last.executable.path,
  ]);
  final expected =
      _run(builds.last.executable.path, program.args).stdout as List<int>;
  _check(
    program.name,
    expected,
    _run(builds.first.executable.path, program.args),
  );
  for (var round = 0; round < 6; round++) {
    for (final build in round.isEven ? builds : builds.reversed) {
      final exe = build.executable.path;
      final watch = Stopwatch()..start();
      final output = _run(exe, program.args);
      watch.stop();
      _check(program.name, expected, output);
      build.micros.add(watch.elapsedMicroseconds);
      build.rss.add(_peakRss(exe, program.args));
    }
  }
  for (final build in builds) {
    final size = formatBytes(build.executable.lengthSync());
    final memory = formatBytes(_median(build.rss));
    final time = formatTime(_median(build.micros));
    print('| ${program.name} | ${build.compiler} | $size | $memory | $time |');
  }
}

// Read this process's peak RSS on a separate run so the timer measures the
// executable directly. Darwin reports bytes and GNU time reports KiB.
int _peakRss(String exe, List<String> args) {
  if (Platform.isMacOS) {
    final result = _run('/usr/bin/time', ['-l', exe, ...args]);
    final match = RegExp(
      r'^\s*(\d+)\s+maximum resident set size\s*$',
      multiLine: true,
    ).firstMatch(result.stderr as String)!;
    return int.parse(match[1]!);
  }
  if (Platform.isLinux) {
    final result = _run('/usr/bin/time', ['-f', 'rss=%M', exe, ...args]);
    final match = RegExp(
      r'^rss=(\d+)$',
      multiLine: true,
    ).firstMatch(result.stderr as String)!;
    return int.parse(match[1]!) * 1024;
  }
  throw UnsupportedError(
    'Peak RSS is unavailable on ${Platform.operatingSystem}.',
  );
}

ProcessResult _run(String command, List<String> args) {
  final result = Process.runSync(
    command,
    args,
    workingDirectory: File.fromUri(Platform.script).parent.path,
    environment: const {'LC_ALL': 'C'},
    stdoutEncoding: null,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      args,
      result.stderr as String,
      result.exitCode,
    );
  }
  return result;
}

void _check(String name, List<int> expected, ProcessResult result) {
  final actual = result.stdout as List<int>;
  if (actual.length == expected.length) {
    var i = 0;
    while (i < expected.length && actual[i] == expected[i]) {
      i++;
    }
    if (i == expected.length) return;
  }
  throw StateError('$name produced different output.');
}

double _median(List<int> samples) {
  samples.sort();
  final middle = samples.length ~/ 2;
  return (samples[(samples.length - 1) ~/ 2] + samples[middle]) / 2;
}

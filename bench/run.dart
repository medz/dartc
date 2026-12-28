import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'answers.dart';
import 'format.dart';
import 'programs.dart';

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
    for (final program in _benchmarkPrograms(bench, scratch)) {
      _compare(program, dartc, scratch);
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

List<_Program> _benchmarkPrograms(Uri bench, Directory scratch) {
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
    for (final entry in benchPrograms(bench.resolve('programs/')))
      (name: entry.name, entry: File.fromUri(entry.uri), args: entry.arguments),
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
  _run(dartc, ['build', input, '-o', builds.first.executable.path]);
  _run(Platform.resolvedExecutable, [
    'compile',
    'exe',
    input,
    '-o',
    builds.last.executable.path,
  ]);
  final expected = benchAnswer(program.name, program.args);
  for (final build in builds) {
    _check(program.name, expected, _run(build.executable.path, program.args));
  }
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

/// The peak memory of a run of its own, so that the timer measures only the
/// program.
int _peakRss(String exe, List<String> args) {
  final [command, ...rest] = measured(exe, args);
  return peakBytes(_run(command, rest).stderr as String);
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

void _check(String name, ExpectedOutput expected, ProcessResult result) {
  if (!expected.accepts(utf8.decode(result.stdout as List<int>))) {
    throw StateError('$name produced different output.');
  }
}

double _median(List<int> samples) {
  samples.sort();
  final middle = samples.length ~/ 2;
  return (samples[(samples.length - 1) ~/ 2] + samples[middle]) / 2;
}

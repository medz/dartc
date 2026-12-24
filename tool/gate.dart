import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../bench/programs.dart';

const _usage = '''
Usage: dart tool/gate.dart [--compiler=<checkout>] [--out=<file>] [--base=<file>]

Builds dartc from <checkout>, this one by default, and measures the bytes of
what it builds and the instructions that callgrind counts. The programs are
always those of this checkout. With --base, the file that --out wrote for an
earlier commit, it fails if this one is larger or slower than
bench/README.md allows. Needs Linux, valgrind and GNU time.''';

/// How much an instruction count may rise, and how far it may be from the
/// recorded one.
const _tolerance = 0.005;

/// How far a count may move and still count as unmoved.
const _noise = 0.001;

/// What the counts of a build are rounded to. The analyzer does a little more
/// or less work as its timers fire, a hundred times less than this.
const _grain = 10000000;

/// Where the gate builds. The path is an argument of what it measures, so it
/// is the same for every commit.
const _directory = 'build/gate';
const _recorded = 'bench/gate/recorded.json';

typedef _Values = Map<String, int>;

Future<void> main(List<String> arguments) async {
  String? option(String name) => arguments
      .where((a) => a.startsWith('--$name='))
      .firstOrNull
      ?.substring(name.length + 3);
  final options = ['compiler', 'out', 'base'];
  if (!Platform.isLinux ||
      arguments.any((a) => !options.any((o) => a.startsWith('--$o=')))) {
    stderr.writeln(_usage);
    exit(64);
  }
  final checkout = Directory(option('compiler') ?? '.').absolute;
  final out = option('out');
  final base = option('base');
  final measured = _measure(checkout);
  final recorded = File('${checkout.path}/$_recorded');
  final result = <String, Object?>{
    ...measured,
    'recorded': recorded.existsSync()
        ? jsonDecode(recorded.readAsStringSync())
        : null,
  };
  if (out != null) {
    File(out).writeAsStringSync('${_encode(result)}\n');
  }
  final before = base == null
      ? null
      : jsonDecode(File(base).readAsStringSync()) as Map<String, Object?>;
  _report(_table(before, result));
  if (before == null) return;
  final failures = _judge(before, result);
  if (failures.isEmpty) return;
  _report(
    '\n${failures.join('\n')}\n\n'
    'To accept what this commit measures, write it to $_recorded and say why '
    'in the pull request:\n\n```json\n'
    '${_encode({'bytes': measured['bytes'], 'instructions': measured['instructions']})}'
    '\n```',
  );
  exitCode = 1;
}

String _encode(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

/// Prints [text] and adds it to the summary of a CI job.
void _report(String text) {
  stdout.writeln(text);
  final summary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (summary != null) {
    File(summary).writeAsStringSync('$text\n', mode: FileMode.append);
  }
}

Map<String, _Values> _measure(Directory checkout) {
  Directory(_directory).createSync(recursive: true);
  final bytes = <String, int>{}, instructions = <String, int>{};
  final time = <String, int>{}, memory = <String, int>{};

  const dartc = '$_directory/dartc';
  void cost(String name, List<String> command, {String? directory}) {
    final (milliseconds, kibibytes) = _timed(command, directory);
    time[name] = milliseconds;
    memory[name] = kibibytes;
  }

  cost('dartc', [
    Platform.resolvedExecutable,
    'tool/build.dart',
    '--checkout=.',
    File(dartc).absolute.path,
  ], directory: checkout.path);
  bytes['dartc'] = File(dartc).lengthSync();

  final programs = [
    for (final name in ['hello', 'medium'])
      (
        name: name,
        uri: Uri.file('bench/gate/$name.dart'),
        arguments: <String>[],
      ),
    ...benchPrograms(Uri.directory('bench/programs')),
  ];
  for (final program in programs) {
    final output = '$_directory/${program.name}';
    _run([dartc, program.uri.toFilePath(), '-o', output]);
    bytes[program.name] = File(output).lengthSync();
    instructions['run ${program.name}'] = _count([
      output,
      ...program.arguments,
    ]);
  }
  for (final name in ['hello', 'medium']) {
    final count = _count([
      dartc,
      'bench/gate/$name.dart',
      '-o',
      '$_directory/$name',
    ]);
    instructions['build $name'] = (count / _grain).round() * _grain;
  }

  // A large program, whose build is timed. It has the packages of this
  // checkout only from a file inside it.
  final style = Isolate.resolvePackageUriSync(
    Uri.parse('package:dart_style/dart_style.dart'),
  )!;
  const entry = '$_directory/dart_style.dart', large = '$_directory/dart_style';
  File.fromUri(style.resolve('../bin/format.dart')).copySync(entry);
  cost('dart_style', [File(dartc).absolute.path, entry, '-o', large]);
  bytes['dart_style'] = File(large).lengthSync();
  return {
    'bytes': bytes,
    'instructions': instructions,
    'milliseconds': time,
    'peak KiB': memory,
  };
}

ProcessResult _run(
  List<String> command, {
  String? directory,
  bool clean = false,
}) {
  final result = Process.runSync(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
    environment: clean ? const {'LC_ALL': 'C'} : null,
    includeParentEnvironment: !clean,
  );
  if (result.exitCode != 0) {
    stderr.writeln(
      'Failed with ${result.exitCode}: ${command.join(' ')}\n'
      '${result.stdout}${result.stderr}',
    );
    exit(1);
  }
  return result;
}

/// The instructions that [command] executes, in an empty environment.
int _count(List<String> command) {
  const profile = '$_directory/callgrind.out';
  _run([
    '/usr/bin/valgrind',
    '--tool=callgrind',
    '--callgrind-out-file=$profile',
    ...command,
  ], clean: true);
  final summary = File(profile)
      .readAsLinesSync()
      .lastWhere((line) => line.startsWith('summary:'));
  return int.parse(summary.substring('summary:'.length).trim());
}

/// How long [command] takes and the peak of its memory.
(int, int) _timed(List<String> command, String? directory) {
  final report = File('$_directory/time').absolute.path;
  _run([
    '/usr/bin/time',
    '-f',
    '%e %M',
    '-o',
    report,
    ...command,
  ], directory: directory);
  final [seconds, kibibytes] = File(report)
      .readAsStringSync()
      .trim()
      .split(' ');
  return ((double.parse(seconds) * 1000).round(), int.parse(kibibytes));
}

_Values _values(Object? results, String kind) => {
  if (results case final Map<String, Object?> results)
    if (results[kind] case final Map<String, Object?> values)
      for (final MapEntry(:key, :value) in values.entries) key: value as int,
};

String _table(Map<String, Object?>? before, Map<String, Object?> after) {
  final rows = [
    '| Measure | Of | Before | After | Change |',
    '| --- | --- | ---: | ---: | ---: |',
  ];
  for (final kind in ['bytes', 'instructions', 'milliseconds', 'peak KiB']) {
    final old = _values(before, kind);
    for (final MapEntry(:key, :value) in _values(after, kind).entries) {
      final was = old[key];
      final change = was == null
          ? ''
          : '${value > was ? '+' : ''}'
                '${((value - was) * 100 / was).toStringAsFixed(3)}%';
      rows.add('| $kind | $key | ${was ?? ''} | $value | $change |');
    }
  }
  return rows.join('\n');
}

/// Why [after] may not follow [before]. A recorded value that a commit changed
/// accepts what it covers.
List<String> _judge(Map<String, Object?> before, Map<String, Object?> after) {
  final failures = <String>[];
  for (final kind in ['bytes', 'instructions']) {
    final now = _values(after, kind), old = _values(before, kind);
    final records = _values(after['recorded'], kind);
    final former = _values(before['recorded'], kind);
    for (final name in old.keys.where((name) => !now.containsKey(name))) {
      failures.add('- $kind of $name: no longer measured.');
    }
    for (final MapEntry(key: name, value: value) in now.entries) {
      final was = old[name], record = records[name];
      final accepted = record != null && record != former[name];
      final why = kind == 'bytes'
          ? _larger(value, was, accepted ? record : null)
          : _slower(value, was, record, accepted: accepted);
      if (why != null) failures.add('- $kind of $name: $why');
    }
  }
  return failures;
}

String? _larger(int value, int? was, int? accepted) {
  final limit = accepted ?? was;
  return limit == null || value <= limit
      ? null
      : '$value, ${value - limit} more than $limit.';
}

String? _slower(int value, int? was, int? record, {required bool accepted}) {
  if (record == null) return 'no value is recorded for it.';
  // A count that the commit did not move is not its to answer for.
  final rose = was == null || value > was * (1 + _noise);
  final fell = was != null && value < was * (1 - _noise);
  if (!accepted && was != null && value > was * (1 + _tolerance)) {
    return '$value, more than ${_tolerance * 100}% above $was.';
  }
  if ((accepted || rose) && value > record * (1 + _tolerance)) {
    return '$value, more than ${_tolerance * 100}% above the recorded $record.';
  }
  if ((accepted || fell) && value < record * (1 - _tolerance)) {
    return '$value, well below the recorded $record. Record it, so that the '
        'gain cannot be lost unnoticed.';
  }
  return null;
}

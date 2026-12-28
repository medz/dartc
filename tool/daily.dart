/// Compares dartc with the Dart SDK on programs of real size, and with what it
/// took on the days before.
library;

import 'dart:convert';
import 'dart:io';

import 'daily_programs.dart';
import 'daily_record.dart';

const _usage = '''
Usage: dart tool/daily.dart [--history=<file>] [--report=<file>]
       [--rounds=<n>] [--only=<program>,…]

Builds dartc, and then the programs of bench/daily, dart_style and dartc itself
with dartc and with the Dart SDK that runs this, in turns. Runs what both built,
in turns too. Prints a table of the medians of three rounds, or of --rounds.

--history keeps what each day took. A day is compared with the days in it and
added to it. What takes a tenth more is measured again before it is told.
--report gets the text of an issue, and is empty when nothing is worse. It needs
Linux and GNU time at /usr/bin/time.''';

/// The days that the history keeps.
const _kept = 365;

/// The least time of one sample. A shorter program runs more often in it.
const _sampled = Duration(seconds: 1);

void main(List<String> arguments) {
  final options = <String, String>{};
  for (final argument in arguments) {
    final match = RegExp('^--(history|report|rounds|only)=(.+)\$')
        .firstMatch(argument);
    if (match == null) {
      stderr.writeln(_usage);
      exit(64);
    }
    options[match[1]!] = match[2]!;
  }
  final history = switch (options['history']) {
    final path? => File(path),
    _ => null,
  };
  final before = [
    if (history != null && history.existsSync())
      for (final day in jsonDecode(history.readAsStringSync()) as List)
        DailyRecord.fromJson(day as Map<String, Object?>),
  ];

  final compiler = _buildCompiler();
  final scratch = Directory('bench/daily/.dart_tool')
    ..createSync(recursive: true);
  final work = scratch.createTempSync('measured-');
  try {
    final only = options['only']?.split(',');
    final daily = _Daily(work.path, int.parse(options['rounds'] ?? '3'), [
      for (final program in prepareDaily(work, compiler))
        if (only == null || only.contains(program.name)) program,
    ]);
    daily.measure();
    if (worseThan(before, daily.record) case final first
        when first.isNotEmpty) {
      daily.measure({for (final worse in first) worse.what});
    }
    final today = daily.record, worse = worseThan(before, today);
    final report = dailyReport(worse, daily.wrong, today);
    stdout.write(report.isEmpty ? dailyTable(today) : report);
    if (options['report'] case final path?) {
      File(path).writeAsStringSync(report);
    }
    final days = [...before, today];
    history?.writeAsStringSync(
      '[\n${days.skip(days.length > _kept ? days.length - _kept : 0).map(jsonEncode).join(',\n')}\n]\n',
    );
  } finally {
    work.deleteSync(recursive: true);
  }
}

const _dartc = 'build/dartc';

/// Builds dartc and tells where its source is as one program.
String _buildCompiler() {
  final result = _start([
    Platform.resolvedExecutable,
    'tool/build.dart',
    '--checkout=.',
    _dartc,
  ]);
  if (result.exitCode != 0) {
    stderr.write('${result.stdout}${result.stderr}');
    exit(1);
  }
  return RegExp(
    r'^Compiler entry (.+)$',
    multiLine: true,
  ).firstMatch(result.stdout as String)![1]!;
}

ProcessResult _start(List<String> command, {String? directory}) =>
    Process.runSync(
      command.first,
      command.sublist(1),
      workingDirectory: directory,
      // Without a cache every build of a day does the same.
      environment: const {'DARTC_CACHE': '', 'LC_ALL': 'C'},
      // What a program prints may be no text.
      stdoutEncoding: latin1,
    );

/// What one build or one sample of runs took.
typedef _Sample = Map<String, num>;

final class _Daily(
  final String work,
  final int rounds,
  final List<DailyProgram> programs,
) {
  /// The samples of dartc and of the Dart SDK, by what was built or run.
  final _samples = <String, (List<_Sample>, List<_Sample>)>{};

  /// What dartc built that fails or tells something else.
  final wrong = <String>[];

  /// Measures the builds and runs that [only] names, or all.
  void measure([Set<String>? only]) {
    for (final program in programs) {
      final built = 'compile ${program.name}', ran = 'run ${program.name}';
      if (only == null || only.contains(built)) {
        stderr.writeln(built);
        if (!_turns(built, (ours) => _build(program, ours))) continue;
      }
      if (program.arguments == null) continue;
      if (only == null || only.contains(ran)) {
        stderr.writeln(ran);
        final times = _launch(program);
        if (times == null) continue;
        _turns(ran, (ours) => _run(program, ours, times));
      }
    }
  }

  /// Takes a sample of dartc and of the Dart SDK in each round, and changes
  /// which is first. Tells whether dartc did all of it.
  bool _turns(String what, _Sample? Function(bool ours) sample) {
    final (ours, theirs) = _samples[what] ??= ([], []);
    for (var round = 0; round < rounds; round++) {
      for (final first in [true, false]) {
        final mine = first == round.isEven, took = sample(mine);
        if (took == null) {
          _samples.remove(what);
          return false;
        }
        (mine ? ours : theirs).add(took);
      }
    }
    return true;
  }

  String _output(DailyProgram program, bool ours) =>
      File('$work/${program.name}.${ours ? 'dartc' : 'sdk'}').absolute.path;

  _Sample? _build(DailyProgram program, bool ours) {
    final output = _output(program, ours);
    final took = _timed([
      if (ours) ...[
        File(_dartc).absolute.path,
        'build',
      ] else ...[
        Platform.resolvedExecutable,
        'compile',
        'exe',
      ],
      program.entry,
      ...['-o', output],
    ]);
    if (took case (final sample?, _)) {
      return {...sample, 'bytes': File(output).lengthSync()};
    }
    _fail(ours, '${program.name} does not compile', took.$2);
    return null;
  }

  /// Runs what both compilers made of [program] once and compares what it
  /// tells. Answers how often one sample has to run it, or null if it fails.
  int? _launch(DailyProgram program) {
    final told = <String>[];
    var shortest = _sampled;
    for (final ours in [true, false]) {
      final watch = Stopwatch()..start();
      final (sample, text) = _timed(_runs(program, ours, 1), program.directory);
      if (watch.elapsed < shortest) shortest = watch.elapsed;
      if (sample == null) {
        _fail(ours, '${program.name} fails', text);
        return null;
      }
      told.add(text.replaceAll(RegExp(r'\d+\.\d+ seconds'), ''));
    }
    if (told.first != told.last) {
      wrong.add('${program.name} prints something else');
    }
    return (_sampled.inMicroseconds / shortest.inMicroseconds).ceil();
  }

  _Sample? _run(DailyProgram program, bool ours, int times) {
    final (sample, text) = _timed(
      _runs(program, ours, times),
      program.directory,
    );
    if (sample == null) {
      _fail(ours, '${program.name} fails', text);
      return null;
    }
    return {
      for (final MapEntry(:key, :value) in sample.entries)
        key: key == 'peak' ? value : value / times,
    };
  }

  /// The command that runs [program] so many [times], one after the other.
  List<String> _runs(DailyProgram program, bool ours, int times) => [
    'sh',
    '-c',
    'input=\$1 left=\$2; shift 2\n'
        'while [ \$left -gt 0 ]; do\n'
        '  "\$@" < "\$input" || exit; left=\$((left - 1))\n'
        'done',
    'sh',
    program.input ?? '/dev/null',
    '$times',
    _output(program, ours),
    ...program.arguments!,
  ];

  /// What [command] took, or null if it failed, and what it told.
  (_Sample?, String) _timed(List<String> command, [String? directory]) {
    final report = File('$work/time').absolute;
    final result = _start([
      '/usr/bin/time',
      ...['-o', report.path, '-f', '%e %U %S %M'],
      ...command,
    ], directory: directory);
    final text = '${result.stdout}${result.stderr}';
    if (result.exitCode != 0) return (null, text);
    final [seconds, user, system, kibibytes] = [
      for (final number in report.readAsStringSync().trim().split(' '))
        num.parse(number),
    ];
    return (
      {'seconds': seconds, 'cpu': user + system, 'peak': kibibytes * 1024},
      text,
    );
  }

  /// What dartc fails at is reported. The Dart SDK has to do all of it.
  void _fail(bool ours, String what, String text) {
    stderr.writeln(text);
    if (!ours) throw StateError('Built by the Dart SDK, $what.');
    wrong.add(what);
  }

  DailyRecord get record => .new(
    DateTime.now().toUtc().toIso8601String().substring(0, 16),
    (_start(['git', 'rev-parse', '--short', 'HEAD']).stdout as String).trim(),
    Platform.version.split(' ').first,
    RegExp(r'model name\s*: (.+)')
            .firstMatch(File('/proc/cpuinfo').readAsStringSync())?[1] ??
        'unknown',
    {
      for (final MapEntry(key: what, value: (ours, theirs)) in _samples.entries)
        what: {
          for (final measure in ours.first.keys)
            measure: (_middle(ours, measure), _middle(theirs, measure)),
        },
    },
  );
}

num _middle(List<_Sample> samples, String measure) => num.parse(
  median([for (final s in samples) s[measure]!]).toStringAsFixed(4),
);

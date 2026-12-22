part of 'compare.dart';

/// Record observations outside the timed interval, in the order collected.
void recordMeasurement(String kind, String name, Map<String, Object> fields) {
  if (Platform.environment['DARTC_BENCH_LOG'] case final path?) {
    final record = {
      'target': _target(),
      'kind': kind,
      'program': name,
      ...fields,
    };
    File(path).writeAsStringSync('${jsonEncode(record)}\n', mode: .append);
  }
}

/// Rotate first position and reverse every other round. Every pair trades
/// places, including both copies of the baseline.
List<int> benchOrder(int round, int count) {
  final order = List.generate(count, (i) => (round ~/ 2 + i) % count);
  return round.isEven ? order : order.reversed.toList();
}

const referenceRuns = 16;

final class _Reading(
  final int ns,
  final int rss, [
  final int? user,
  final int? system,
  final int? faults,
]);

/// Keep the samples paired. Only the summary statistics need sorting.
final class _Sample(final List<_Reading> observations) {
  late final _micros = [for (final r in observations) r.ns / 1000]..sort();

  double get median =>
      (_micros[(_micros.length - 1) ~/ 2] + _micros[_micros.length ~/ 2]) / 2;

  double get spread => _micros.length < 4
      ? _micros.last - _micros.first
      : _micros[_micros.length - 2] - _micros[1];

  int get rss => observations.map((r) => r.rss).reduce(max);

  /// Each batch includes a whole number of rotations. Report cost per
  /// process and the largest resident set seen in any of its launches.
  _Sample batches(int count) {
    final groups = <_Reading>[];
    for (var i = 0; i < observations.length; i += count) {
      final group = observations.getRange(i, i + count);
      final ns = group.fold(0, (sum, r) => sum + r.ns);
      groups.add(
        _Reading((ns / count).round(), group.map((r) => r.rss).reduce(max)),
      );
    }
    return _Sample(groups);
  }

  Map<String, Object> report(String name, String path, int work) => {
    'name': name,
    'textBytes': textBytes(path),
    'fileBytes': File(path).lengthSync(),
    'perSecond': work * 1000000 / median,
    'nanoseconds': observations.map((r) => r.ns).toList(),
    'rssBytes': observations.map((r) => r.rss).toList(),
    if (observations.first.user != null) ...{
      'userMicros': observations.map((r) => r.user).toList(),
      'systemMicros': observations.map((r) => r.system).toList(),
      'minorFaults': observations.map((r) => r.faults).toList(),
    },
  };
}

List<_Sample> _references(
  List<String> paths,
  List<String> labels,
  List<String> arguments,
  ExpectedOutput expected,
  String? timer,
  String name,
  int work,
) {
  List<_Sample> run(int count) => _time(
    paths,
    arguments,
    expected,
    referenceRuns * count,
    timer,
    name: name,
    kind: count == 1 ? 'native' : 'extended',
    labels: labels,
    work: work,
  );
  void show(List<_Sample> samples) {
    print('| Program | File | Text | Time | Spread | Peak RSS | vs C |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    for (final (i, label) in labels.indexed) {
      _row(
        label,
        paths[i],
        samples[i],
        i == 0 || i == labels.length - 1
            ? ''
            : _verdict(samples.first, samples[i], samples.last),
      );
    }
  }

  final initial = run(1);
  show(initial);
  if (timer == null ||
      _verdict(initial.first, initial[1], initial.last) != 'inconclusive') {
    return initial;
  }
  final period = 2 * paths.length;
  final shortest = initial.map((s) => s.median).reduce(min);
  final count = period * (1200000 / (shortest * period)).ceil();
  final extra = run(count);
  print('\n$referenceRuns new batches of $count launches per program\n');
  show([for (final s in extra) s.batches(count)]);
  final all = [
    for (final (i, s) in initial.indexed)
      _Sample([...s.observations, ...extra[i].observations]),
  ];
  print(
    '\nAll ${all.first.observations.length} individual launches per program\n',
  );
  show(all);
  return all;
}

/// One untimed launch checks each answer and pays for signature validation.
List<_Sample> _time(
  List<String> executables,
  List<String> arguments,
  ExpectedOutput expected,
  int runs,
  String? nativeTimer, {
  required String name,
  required String kind,
  required List<String> labels,
  int work = 1,
}) {
  final readings = [for (final _ in executables) <_Reading>[]];
  void check(String executable, String answer) {
    if (!expected.accepts(answer)) {
      throw StateError('$executable printed something else.');
    }
  }

  for (final exe in executables) {
    check(exe, _run(exe, arguments, null).stdout as String);
  }
  final order = List.generate(runs, (r) => benchOrder(r, executables.length));
  if (kind == 'extended' && nativeTimer != null) {
    // Keep the measuring parent alive for complete rotations. Every child
    // has a separate fork-to-wait interval, answer and resource reading.
    for (var first = 0; first < runs; first += referenceRuns) {
      final rotations = order.getRange(first, first + referenceRuns);
      final indices = rotations.expand((p) => p).toList();
      final result = _run(nativeTimer, [
        '--batch',
        for (final i in indices) executables[i],
        '--',
        ...arguments,
      ], null);
      final answers = (result.stdout as String).split('\x00');
      final stats = _nativeReport.allMatches(result.stderr as String).toList();
      if (answers.length != indices.length + 1 ||
          answers.last.isNotEmpty ||
          stats.length != indices.length) {
        throw StateError('Incomplete native measurement for $name.');
      }
      for (final (j, i) in indices.indexed) {
        check(executables[i], answers[j]);
        readings[i].add(_reading(stats[j]));
      }
    }
  } else {
    for (final indices in order) {
      for (final i in indices) {
        final watch = Stopwatch()..start();
        final result = _run(nativeTimer ?? '/usr/bin/time', [
          if (nativeTimer == null) Platform.isMacOS ? '-l' : '-v',
          executables[i],
          ...arguments,
        ], null);
        watch.stop();
        check(executables[i], result.stdout as String);
        final report = result.stderr as String;
        readings[i].add(
          nativeTimer == null
              ? _Reading(watch.elapsedMicroseconds * 1000, peakBytes(report))
              : _nativeSample(report),
        );
      }
    }
  }
  final samples = readings.map(_Sample.new).toList();
  recordMeasurement(kind, name, {
    'order': order,
    'work': work,
    'stdoutSha256': expected.hash,
    'arms': [
      for (final (i, exe) in executables.indexed)
        samples[i].report(labels[i], exe, work),
    ],
  });
  return samples;
}

final _nativeReport = RegExp(r'\ndartc-time (\d+) (\d+) (\d+) (\d+) (\d+)\n');

_Reading _reading(Match sample) => _Reading(
  int.parse(sample[1]!),
  int.parse(sample[2]!),
  int.parse(sample[3]!),
  int.parse(sample[4]!),
  int.parse(sample[5]!),
);

_Reading _nativeSample(String report) =>
    _reading(_nativeReport.allMatches(report).single);

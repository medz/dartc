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

typedef _Reading = (int, int);

/// Keep the samples paired. Only the summary statistics need sorting.
final class _Sample(final List<_Reading> observations) {
  late final _micros = [for (final (ns, _) in observations) ns / 1000]..sort();

  double get median =>
      (_micros[(_micros.length - 1) ~/ 2] + _micros[_micros.length ~/ 2]) / 2;

  double get spread => _micros.length < 4
      ? _micros.last - _micros.first
      : _micros[_micros.length - 2] - _micros[1];

  int get rss => observations.map((r) => r.$2).reduce(max);

  /// Each batch includes a whole number of rotations. Report cost per
  /// process and the largest resident set seen in any of its launches.
  _Sample batches(int count) {
    final groups = <_Reading>[];
    for (var i = 0; i < observations.length; i += count) {
      final group = observations.getRange(i, i + count);
      final ns = group.fold(0, (sum, r) => sum + r.$1);
      groups.add(((ns / count).round(), group.map((r) => r.$2).reduce(max)));
    }
    return _Sample(groups);
  }

  Map<String, Object> report(String name, String path, int work) => {
    'name': name,
    'textBytes': textBytes(path),
    'fileBytes': File(path).lengthSync(),
    'perSecond': work * 1000000 / median,
    'nanoseconds': observations.map((r) => r.$1).toList(),
    'rssBytes': observations.map((r) => r.$2).toList(),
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
        i == 0 || i == 3 ? '' : _verdict(samples[0], samples[i], samples[3]),
      );
    }
  }

  final initial = run(1);
  show(initial);
  if (timer == null ||
      _verdict(initial[0], initial[1], initial[3]) != 'inconclusive') {
    return initial;
  }
  final period = 2 * paths.length;
  final shortest = initial.map((s) => s.median).reduce(min);
  final count = period * (300000 / (shortest * period)).ceil();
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
  void check(String executable, ProcessResult result) {
    if (!expected.accepts(result.stdout as String)) {
      throw StateError('$executable printed something else.');
    }
  }

  for (final exe in executables) {
    check(exe, _run(exe, arguments, null));
  }
  final order = List.generate(runs, (r) => benchOrder(r, executables.length));
  for (final indices in order) {
    for (final i in indices) {
      final watch = Stopwatch()..start();
      final result = _run(nativeTimer ?? '/usr/bin/time', [
        if (nativeTimer == null) Platform.isMacOS ? '-l' : '-v',
        executables[i],
        ...arguments,
      ], null);
      watch.stop();
      check(executables[i], result);
      final report = result.stderr as String;
      readings[i].add(
        nativeTimer == null
            ? (watch.elapsedMicroseconds * 1000, peakBytes(report))
            : _nativeSample(report),
      );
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

_Reading _nativeSample(String report) {
  final sample = RegExp(r'\ndartc-time (\d+) (\d+)\n$').firstMatch(report)!;
  return (int.parse(sample[1]!), int.parse(sample[2]!));
}

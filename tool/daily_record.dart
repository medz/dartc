/// What one day measured, and what is worse than on the days before.
library;

/// What is measured of a build or of a run.
const dailyMeasures = ['seconds', 'cpu', 'peak', 'bytes'];

/// How much more than on the days before is told.
const _line = 1.1;

/// How many bytes more a peak has to be too. That of a small program moves by a
/// tenth with a few pages.
const _peakFloor = 2 << 20;

/// The days that a day is compared with.
const _days = 14;

bool _isTime(String measure) => measure == 'seconds' || measure == 'cpu';

/// The values of dartc and of the Dart SDK of one build or run.
typedef Pair = (num, num);

/// What one day measured on one machine.
final class DailyRecord(
  final String date,
  final String commit,

  /// The Dart SDK that dartc is compared with.
  final String sdk,

  /// The processor of the machine.
  final String cpu,

  /// The values of each of [dailyMeasures], by what was built or run.
  final Map<String, Map<String, Pair>> values,
) {
  factory fromJson(Map<String, Object?> json) => .new(
    json['date'] as String,
    json['commit'] as String,
    json['sdk'] as String,
    json['cpu'] as String,
    {
      for (final MapEntry(:key, :value) in (json['values'] as Map).entries)
        key as String: {
          for (final MapEntry(:key, :value) in (value as Map).entries)
            key as String: switch (value) {
              [final num ours, final num theirs] => (ours, theirs),
              _ => throw FormatException('Not two numbers: $value'),
            },
        },
    },
  );

  Map<String, Object?> toJson() => {
    'date': date,
    'commit': commit,
    'sdk': sdk,
    'cpu': cpu,
    'values': {
      for (final MapEntry(:key, :value) in values.entries)
        key: {
          for (final MapEntry(:key, value: (ours, theirs)) in value.entries)
            key: [ours, theirs],
        },
    },
  };

  /// What two days are compared by, or null if this day did not measure it.
  ///
  /// Time is what dartc takes for each 1 that the SDK takes, which stands for
  /// the machine, because that differs by the day. Memory and size do not
  /// depend on how fast it is, and the peak of the SDK moves by a third.
  double? level(String what, String measure) =>
      switch (values[what]?[measure]) {
        (final ours, final theirs) when _isTime(measure) =>
          theirs > 0 ? ours / theirs : null,
        (final ours, _) => ours.toDouble(),
        null => null,
      };
}

/// Something that takes more than before.
typedef Worse = ({String what, String measure, double before, double now});

/// What of [today] is worse than the best of the days [before], oldest first.
///
/// The best is what dartc held for three days: the lowest median of three days
/// in a row. So one lucky day is no measure for the next, and a loss is told
/// until it is won back or two weeks old, also one that came in small steps.
/// Only days with the same Dart SDK count, and for time only those on the same
/// processor: one may favor dartc by a quarter more than another does.
List<Worse> worseThan(List<DailyRecord> before, DailyRecord today) {
  final same = [
    for (final day in before)
      if (day.sdk == today.sdk) day,
  ];
  final days = same.skip(same.length > _days ? same.length - _days : 0);
  final alike = days.where((day) => day.cpu == today.cpu);
  return [
    for (final MapEntry(key: what, value: measures) in today.values.entries)
      for (final measure in measures.keys)
        if (today.level(what, measure) case final now?)
          if (_best([
                for (final day in _isTime(measure) ? alike : days)
                  ?day.level(what, measure),
              ])
              case final best?
              when now > best * _line &&
                  (measure != 'peak' || now - best >= _peakFloor))
            (what: what, measure: measure, before: best, now: now),
  ];
}

double? _best(List<double> levels) {
  if (levels.isEmpty) return null;
  if (levels.length < 3) return median(levels).toDouble();
  return [
    for (var i = 3; i <= levels.length; i++) median(levels.sublist(i - 3, i)),
  ].reduce((a, b) => a < b ? a : b).toDouble();
}

num median(List<num> values) {
  final sorted = [...values]..sort(), middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// The page of [today]: a row for each program.
String dailyTable(DailyRecord today) {
  final page = StringBuffer(
    'dartc ${today.commit} and Dart ${today.sdk} on ${today.cpu}, in turns. '
    'Each cell is dartc, the Dart SDK.\n',
  );
  for (final kind in ['compile', 'run']) {
    final rows = today.values.entries.where((e) => e.key.startsWith('$kind '));
    if (rows.isEmpty) continue;
    page.write(
      '\n| $kind | Seconds | CPU seconds | Peak MiB '
      '${kind == 'compile' ? '| KiB ' : ''}|\n'
      '| --- | ---: | ---: | ---: |${kind == 'compile' ? ' ---: |' : ''}\n',
    );
    for (final MapEntry(key: what, value: measures) in rows) {
      final cells = [
        for (final measure in dailyMeasures)
          if (measures[measure] case (final ours, final theirs))
            '${_shown(measure, ours)}, ${_shown(measure, theirs)}',
      ];
      page.writeln(
        '| ${what.substring(kind.length + 1)} | ${cells.join(' | ')} |',
      );
    }
  }
  return '$page';
}

String _level(String measure, double level) => switch (measure) {
  'peak' => '${_shown(measure, level)} MiB',
  'bytes' => '${_shown(measure, level)} KiB',
  _ => level.toStringAsFixed(2),
};

String _shown(String measure, num value) => switch (measure) {
  'peak' => (value / (1 << 20)).toStringAsFixed(0),
  'bytes' => (value / (1 << 10)).toStringAsFixed(0),
  _ => value.toStringAsFixed(value < 1 ? 3 : 2),
};

/// The text of the issue about what is [worse], or nothing.
String dailyReport(List<Worse> worse, List<String> wrong, DailyRecord today) {
  if (worse.isEmpty && wrong.isEmpty) return '';
  final page = StringBuffer();
  if (wrong.isNotEmpty) {
    page.write('These do not do what they do when the Dart SDK builds them:\n');
    for (final line in wrong) {
      page.writeln('- $line');
    }
    page.writeln();
  }
  if (worse.isNotEmpty) {
    page.write(
      'These take at least a tenth more than on the days before, and of '
      'memory at least 2 MiB. Of time a number is what dartc takes for each 1 '
      'that the Dart SDK takes on the same machine. `Before` is the lowest '
      'median of three days in a row in the last two weeks, for time of those '
      'on the same processor.\n\n'
      '| What | Measure | Before | Now |\n| --- | --- | ---: | ---: |\n',
    );
    for (final (:what, :measure, :before, :now) in worse) {
      page.writeln(
        '| $what | $measure | ${_level(measure, before)} '
        '| ${_level(measure, now)} |',
      );
    }
    page.writeln();
  }
  page.write(dailyTable(today));
  return '$page';
}

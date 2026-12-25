/// What tool/gate.dart lets pass.
library;

import 'dart:convert';

/// How much the instructions and the allocation of a build may rise in one
/// change, and how much any count may over the changes since a release. In one
/// change the count of a program may not rise.
const _tolerance = 0.005;

/// How much finding frames may add to a program, of all its instructions
/// before.
const _frameTolerance = 0.03;

/// The bytes that lie empty between the tables of a mapped file. Where the
/// tables fit moves with the numbers that the classes get, so the sizes of the
/// compiler and of dart_style are held without them.
const emptyPlaces = 'empty table places';

/// How much the empty places of each may grow, which its size then does not
/// show.
const _emptyTolerance = {'dartc': 64 * 1024, 'dart_style': 4 * 1024};

/// What one kind of measure says of each name.
typedef Values = Map<String, int>;

Values valuesOf(Object? results, String kind) => {
  if (results case final Map<String, Object?> results)
    if (results[kind] case final Map<String, Object?> values)
      for (final MapEntry(:key, :value) in values.entries) key: value as int,
};

String tableOf(Map<String, Object?>? before, Map<String, Object?> after) {
  final rows = [
    '| Measure | Of | Before | After | Change |',
    '| --- | --- | ---: | ---: | ---: |',
  ];
  for (final kind in [
    'bytes',
    'file bytes',
    emptyPlaces,
    'instructions',
    'frame lookups',
    'allocated',
    'collector instructions',
    'large instructions',
    'milliseconds',
    'peak KiB',
  ]) {
    final old = valuesOf(before, kind);
    for (final MapEntry(:key, :value) in valuesOf(after, kind).entries) {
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

/// How large each name of `bytes` may be: what bench/gate/limits.json says.
typedef Limits = Map<String, SizeLimit>;

/// The most bytes that a file may have. Half of what it lost since it had
/// [start] bytes, when it had the [lowest], is taken off for good.
///
/// A [loan] is room for growth that was agreed on before the limits were set.
/// Of it, [owed] bytes were in use when main was last looked at. What main
/// loses of these is paid back and not lent again.
final class const SizeLimit(
  final int start,
  final int lowest, {
  final int loan = 0,
  final int owed = 0,
}) {
  int get _own => (start + lowest) ~/ 2;

  int get bytes => _own + loan;

  /// The limit once main has [size] bytes.
  SizeLimit after(int size) {
    final least = size < lowest ? size : lowest;
    final over = size - (start + least) ~/ 2;
    final owes = over < 0 ? 0 : (over < loan ? over : loan);
    final paid = owes < owed ? owed - owes : 0;
    return SizeLimit(start, least, loan: loan - paid, owed: owes);
  }

  factory fromJson(Map<String, Object?> json) => SizeLimit(
    json['start'] as int,
    json['lowest'] as int,
    loan: json['loan'] as int? ?? 0,
    owed: json['owed'] as int? ?? 0,
  );

  Map<String, int> toJson() => {
    'start': start,
    'lowest': lowest,
    if (loan > 0) ...{'loan': loan, 'owed': owed},
  };
}

/// The limits in [json], which is null where there are none yet.
Limits limitsOf(Object? json) => {
  if (json case final Map<String, Object?> json)
    for (final MapEntry(:key, :value) in json.entries)
      key: SizeLimit.fromJson(value as Map<String, Object?>),
};

/// The limits after main was measured to have [sizes]. A file that is new
/// starts at its size, and one that is gone has no limit.
Limits lowered(Limits limits, Values sizes) => {
  for (final name in sizes.keys.toList()..sort())
    name:
        limits[name]?.after(sizes[name]!) ??
        SizeLimit(sizes[name]!, sizes[name]!),
};

/// What the files of [after] that [since] does not have, or has otherwise,
/// allow [name] of [kind] to grow.
int _allowed(
  Map<String, Object?> since,
  Map<String, Object?> after,
  String kind,
  String name,
) {
  final former = since['accepted'] as Map<String, Object?>? ?? const {};
  var sum = 0;
  for (final MapEntry(:key, :value)
      in (after['accepted'] as Map<String, Object?>).entries) {
    if (jsonEncode(value) != jsonEncode(former[key])) {
      sum += valuesOf(value, kind)[name] ?? 0;
    }
  }
  return sum;
}

/// By how much [name] of [kind] may rise over [than] without a reason: over the
/// commit before, or in all [since] a release.
int _free(
  Map<String, Object?> than,
  String kind,
  String name, {
  bool since = false,
}) {
  final was = valuesOf(than, kind)[name]!;
  return switch (kind) {
    'bytes' => 0,
    emptyPlaces => _emptyTolerance[name] ?? 0,
    'frame lookups' =>
      ((was + (valuesOf(than, 'instructions')[name] ?? 0)) * _frameTolerance)
          .floor(),
    _ when since || name.startsWith('build ') => (was * _tolerance).floor(),
    _ => 0,
  };
}

/// What the other part of the count of the program [name] did, next to [kind].
String _otherPart(
  Map<String, Object?> than,
  Map<String, Object?> after,
  String kind,
  String name,
) {
  final other = switch (kind) {
    'instructions' => 'frame lookups',
    'frame lookups' => 'instructions',
    _ => null,
  };
  final now = valuesOf(after, other ?? '')[name];
  final was = valuesOf(than, other ?? '')[name];
  if (now == null || was == null) return '';
  return ' Its $other, counted apart: $now, '
      '${now < was ? '${was - now} less' : '${now - was} more'}.';
}

/// Which limits [after] raises over [before], and which sizes it raises over
/// their limit.
List<String> _overLimits(
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  final limits = limitsOf(after['limits']);
  final old = valuesOf(before, 'bytes'), now = valuesOf(after, 'bytes');
  return [
    for (final MapEntry(key: name, value: SizeLimit(bytes: was)) in limitsOf(
      before['limits'],
    ).entries)
      if (limits[name] case SizeLimit(:final bytes) when bytes > was)
        '- limit of $name: $bytes, ${bytes - was} more than in the commit it '
            'joins. A limit only falls.',
    for (final MapEntry(key: name, value: SizeLimit(bytes: most))
        in limits.entries)
      if ((old[name], now[name]) case (final was?, final size?)
          when size > was && size > most)
        '- bytes of $name: $size, ${size - most} more than its limit of $most. '
            'No accepted rise lifts it: make $name smaller by as much in the '
            'same change.',
  ];
}

/// Why [after] may not follow [before], and what a file of accepted rises would
/// have to say. Only a file that the commit adds or changes allows anything to
/// it. Since [release], every file added or changed counts. No file lets a size
/// pass its limit, and no commit raises a limit.
({List<String> failures, Map<String, Map<String, int>> moves}) judge(
  Map<String, Object?> before,
  Map<String, Object?> after,
  Map<String, Object?>? release,
) {
  final failures = _overLimits(before, after);
  final moves = <String, Map<String, int>>{};
  for (final kind in [
    'bytes',
    emptyPlaces,
    'instructions',
    'frame lookups',
    'allocated',
  ]) {
    final now = valuesOf(after, kind), old = valuesOf(before, kind);
    final released = valuesOf(release, kind);
    for (final name in old.keys.where((name) => !now.containsKey(name))) {
      failures.add('- $kind of $name: no longer measured.');
    }
    for (final MapEntry(key: name, value: value) in now.entries) {
      final was = old[name];
      if (was == null) continue;
      final own = _allowed(before, after, kind, name);
      // The count of a build moves by up to the tolerance with its input
      // alone, so a second input has to see the rise in that of medium too.
      bool confirmed(Values than) {
        if (kind != 'instructions') return true;
        if (name == 'build second') return false;
        final first = than['build second'];
        return name != 'build medium' ||
            first == null ||
            now['build second']! > first * (1 + _tolerance);
      }

      var needed = 0;
      void refuse(Map<String, Object?> from, int allowed, String what) {
        final than = valuesOf(from, kind)[name]!;
        failures.add(
          '- $kind of $name: $value, ${value - than} more than $what $than'
          '${allowed > 0 ? ', of which $allowed is accepted' : ''}.'
          '${_otherPart(from, after, kind, name)}',
        );
      }

      final rise = _free(before, kind, name);
      // The count of a build that was accepted is as free to move as any.
      if (value > was + rise &&
          !(own > 0 && value <= was + own + rise) &&
          confirmed(old)) {
        refuse(before, own, 'the commit it joins, at');
        needed = value - was;
      }
      // Rises that each pass add up. A value that this commit did not raise is
      // not its to answer for.
      final since = released[name];
      if (since != null && value > was) {
        final all = _allowed(release!, after, kind, name);
        final margin = _free(release, kind, name, since: true);
        if (value > since + all + margin && confirmed(released)) {
          refuse(release, all, 'the release, at');
          final short = value - since - (all - own);
          if (short > needed) needed = short;
        }
      }
      if (needed > 0) (moves[kind] ??= {})[name] = needed;
    }
  }
  return (failures: failures, moves: moves);
}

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

/// The bytes from which a program counts as large. Only a large one has room.
const _large = 1 << 20;

/// The most room of a large program, as a part of its size.
const _room = 0.005;

/// The most bytes that a file may have. Half of what it lost since it had
/// [start] bytes, when it had the [lowest], is room to grow into, but no more
/// than [_room]. All else that it lost is taken off for good.
///
/// A [loan] is room that a fix needed. Of it, [owed] bytes were in use when
/// main was last looked at. What main loses of these is paid back and not lent
/// again.
final class const SizeLimit(
  final int start,
  final int lowest, {
  final int loan = 0,
  final int owed = 0,
}) {
  int get bytes => _own(lowest) + loan;

  int _own(int least) {
    if (least < _large) return least;
    final half = (start - least) ~/ 2, most = (least * _room).floor();
    return least + (half < most ? half : most);
  }

  /// The limit once main has [size] bytes, of which fixes that were not counted
  /// yet added up to [fixes]. They are lent only what they do not find room for.
  SizeLimit after(int size, {int fixes = 0}) {
    final lent = loan + (size - bytes).clamp(0, fixes);
    final least = size < lowest ? size : lowest;
    final owes = (size - _own(least)).clamp(0, lent);
    final paid = owes < owed ? owed - owes : 0;
    return SizeLimit(start, least, loan: lent - paid, owed: owes);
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

/// What bench/gate/limits.json says: the limit of each name of `bytes`, and the
/// files of accepted rises whose fixes are in the loans already.
final class const Limits(
  final Map<String, SizeLimit> bytes, [
  final List<String> counted = const [],
]) {
  /// The limits in [json], which is null where there are none yet.
  factory of(Object? json) => json is! Map<String, Object?>
      ? const Limits({})
      : Limits({
          for (final MapEntry(:key, :value)
              in (json['bytes'] as Map<String, Object?>).entries)
            key: SizeLimit.fromJson(value as Map<String, Object?>),
        }, (json['counted'] as List<Object?>).cast());

  Map<String, Object?> toJson() => {'bytes': bytes, 'counted': counted};

  /// The files of [accepted] that name what they fix and are not counted yet.
  Map<String, Object?> _fixes(Map<String, Object?> accepted) => {
    for (final MapEntry(:key, :value) in accepted.entries)
      if (value case {'fixes': String _} when !counted.contains(key))
        key: value,
  };

  /// How much [accepted] rises that fix something add to the limit of [name].
  int fixesOf(Map<String, Object?> accepted, String name) =>
      _fixes(accepted).values
          .fold(0, (sum, entry) => sum + (valuesOf(entry, 'bytes')[name] ?? 0));

  /// The limits after main was [measured]. A file that is new starts at its
  /// size, and one that is gone has no limit.
  Limits after(Map<String, Object?> measured) {
    final accepted = measured['accepted'] as Map<String, Object?>;
    final sizes = valuesOf(measured, 'bytes');
    return Limits(
      {
        for (final name in sizes.keys.toList()..sort())
          name: switch ((bytes[name], sizes[name]!)) {
            (null, final size) => SizeLimit(size, size),
            (final limit?, final size) => limit.after(
              size,
              fixes: fixesOf(accepted, name),
            ),
          },
      },
      [...counted.where(accepted.containsKey), ..._fixes(accepted).keys]
        ..sort(),
    );
  }
}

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

/// Whether [after] raises a limit of [before] or sets a new one. It may lower
/// one or take it out.
bool _raisesLimits(Limits before, Limits after) =>
    jsonEncode(before.counted) != jsonEncode(after.counted) ||
    after.bytes.entries.any(
      (e) => e.value.bytes > (before.bytes[e.key]?.bytes ?? 0),
    );

/// Which sizes [after] raises over their limit, and whether it raises limits.
List<String> _overLimits(
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  final limits = Limits.of(after['limits']);
  final accepted = after['accepted'] as Map<String, Object?>;
  final old = valuesOf(before, 'bytes'), now = valuesOf(after, 'bytes');
  final failures = <String>[];
  if (before['limits'] != null &&
      _raisesLimits(Limits.of(before['limits']), limits)) {
    failures.add(
      '- bench/gate/limits.json: only the daily run on main sets or raises '
      'limits. A change may lower one or take it out.',
    );
  }
  for (final MapEntry(key: name, value: limit) in limits.bytes.entries) {
    final fixes = limits.fixesOf(accepted, name);
    final most = limit.bytes + fixes;
    final was = old[name], size = now[name];
    if (was == null || size == null || size <= was || size <= most) continue;
    failures.add(
      '- bytes of $name: $size, ${size - most} more than its limit of $most'
      '${fixes > 0 ? ', of which $fixes is for fixes' : ''}. Make $name smaller '
      'by as much in the same change. Only a rise that `fixes` an issue or '
      'follows a clause of the language may pass a limit.',
    );
  }
  return failures;
}

/// Why [after] may not follow [before], and what a file of accepted rises would
/// have to say. Only a file that the commit adds or changes allows anything to
/// it. Since [release], every file added or changed counts. Only a file that
/// names what it fixes lets a size pass its limit.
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

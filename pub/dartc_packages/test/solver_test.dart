import 'dart:math';

import 'package:dartc_packages/src/solver.dart';
import 'package:dartc_packages/src/versions.dart';
import 'package:test/test.dart';

final class _Candidate(
  String version,
  Map<String, String> needs, [
  @override final String? problem,
]) implements Candidate {
  @override
  final Version version = .parse(version);
  @override
  final Map<Object, Versions> needs = {
    for (final MapEntry(:key, :value) in needs.entries) key: .parse(value),
  };
}

final class _Catalog(
  final Map<String, List<_Candidate>> all, [
  final Map<String, String> favorites = const {},
]) implements Catalog<String> {
  @override
  Future<List<Candidate>> versionsOf(String package) async =>
      all[package] ?? [];

  /// `a@x` and `a@y` are two ways to get `a`.
  @override
  bool areRivals(String one, String other) =>
      one.split('@').first == other.split('@').first;

  @override
  Version? favoriteOf(String package) => switch (favorites[package]) {
    null => null,
    final version => .parse(version),
  };
}

Future<String> _solve(_Catalog catalog) async {
  final found = await solveFor('app', catalog);
  return (found.entries.map((e) => '${e.key} ${e.value.version}').toList()
        ..sort())
      .join(', ');
}

Matcher _tells(String message) =>
    throwsA(isA<SolveFailure>().having((it) => it.message, 'message', message));

void main() {
  test('takes the latest versions that fit, and no early ones', () async {
    final catalog = _Catalog({
      'app': [
        _Candidate('0.0.0', {'a': '^1.0.0', 'b': 'any'}),
      ],
      'a': [
        _Candidate('1.0.0', {}),
        _Candidate('1.1.0', {'c': '^1.0.0'}),
        _Candidate('1.2.0', {}, 'needs more'),
        _Candidate('2.0.0', {}),
      ],
      'b': [_Candidate('1.0.0', {}), _Candidate('1.1.0-dev', {})],
      'c': [_Candidate('1.0.0', {}), _Candidate('1.5.0', {})],
    });
    expect(await _solve(catalog), 'a 1.1.0, app 0.0.0, b 1.0.0, c 1.5.0');
  });

  test('keeps a favorite as long as it fits', () async {
    final all = {
      'app': [
        _Candidate('0.0.0', {'a': '^1.0.0'}),
      ],
      'a': [
        _Candidate('0.9.0', {}),
        _Candidate('1.0.0', {}),
        _Candidate('1.1.0', {}),
      ],
    };
    expect(await _solve(_Catalog(all, {'a': '1.0.0'})), contains('a 1.0.0'));
    expect(await _solve(_Catalog(all, {'a': '0.9.0'})), contains('a 1.1.0'));
  });

  test('goes back to an older version', () async {
    // Each new `a` needs a `c` that `b` does not allow.
    final catalog = _Catalog({
      'app': [
        _Candidate('0.0.0', {'a': 'any', 'b': 'any'}),
      ],
      'a': [
        _Candidate('1.0.0', {'c': '^1.0.0'}),
        for (var i = 1; i < 50; i++) _Candidate('1.$i.0', {'c': '^2.$i.0'}),
      ],
      'b': [
        _Candidate('1.0.0', {'c': '<2.0.0'}),
      ],
      'c': [
        _Candidate('1.0.0', {}),
        for (var i = 1; i < 50; i++) _Candidate('2.$i.0', {}),
      ],
    });
    expect(await _solve(catalog), 'a 1.0.0, app 0.0.0, b 1.0.0, c 1.0.0');
  });

  test('tells why there are no versions', _failures);

  test('finds versions exactly when there are some', _randomCases);
}

Future<void> _failures() async {
  await expectLater(
    _solve(
      _Catalog({
        'app': [
          _Candidate('0.0.0', {'a': '^1.0.0', 'b': '^1.0.0'}),
        ],
        'a': [
          _Candidate('1.0.0', {'c': '^1.0.0'}),
        ],
        'b': [
          _Candidate('1.0.0', {'c': '^2.0.0'}),
        ],
        'c': [_Candidate('1.0.0', {}), _Candidate('2.0.0', {})],
      }),
    ),
    _tells(
      'Because b needs c ^2.0.0 and a needs c ^1.0.0, '
      'b and a do not fit together.\n'
      'And because app needs a ^1.0.0, b cannot be used.\n'
      'And because app needs b ^1.0.0, '
      'there are no versions that fit together.',
    ),
  );
  await expectLater(
    _solve(
      _Catalog({
        'app': [
          _Candidate('0.0.0', {'a@x': 'any', 'b': 'any'}),
        ],
        'a@x': [_Candidate('1.0.0', {})],
        'a@y': [_Candidate('1.0.0', {})],
        'b': [
          _Candidate('1.0.0', {'a@y': 'any'}),
        ],
      }),
    ),
    throwsA(isA<SolveFailure>()),
  );
}

Future<void> _randomCases() async {
  var solved = 0, failed = 0;
  for (var seed = 0; seed < 600; seed++) {
    final all = _random(Random(seed));
    final exists = _exists(all);
    try {
      final found = await solveFor('app', _Catalog(all));
      solved++;
      expect(exists, true, reason: 'seed $seed');
      for (final MapEntry(:key, :value) in found.entries) {
        expect(value.problem, null);
        value.needs.forEach((need, versions) {
          expect(
            versions.contains(found[need]!.version),
            true,
            reason: 'seed $seed: $key needs $need $versions',
          );
        });
      }
    } on SolveFailure {
      failed++;
      expect(exists, false, reason: 'seed $seed');
    }
  }
  // Both have to come up for this to show anything.
  expect(solved, greaterThan(100));
  expect(failed, greaterThan(100));
}

const _names = ['a', 'b', 'c', 'd', 'e'];

Map<String, List<_Candidate>> _random(Random random) {
  Map<String, String> needs(int most) => {
    for (var i = random.nextInt(most + 1); i > 0; i--)
      _names[random.nextInt(5)]: switch (random.nextInt(5)) {
        0 => '${random.nextInt(4)}.0.0',
        1 => '>=${random.nextInt(3)}.0.0',
        2 => '<${1 + random.nextInt(3)}.0.0',
        3 => '>${random.nextInt(2)}.0.0 <=${2 + random.nextInt(2)}.0.0',
        _ => 'any',
      },
  };
  return {
    'app': [_Candidate('0.0.0', needs(4))],
    for (final name in _names)
      name: [
        for (var i = 0; i < 4; i++)
          if (random.nextInt(5) > 0)
            _Candidate(
              '$i.0.0',
              needs(3)..remove(name),
              random.nextInt(8) == 0 ? 'is broken' : null,
            ),
      ],
  };
}

/// Whether some choice of versions fits, by trying all.
bool _exists(Map<String, List<_Candidate>> all) {
  bool fits(Map<String, _Candidate> chosen, List<String> open) {
    if (open.isEmpty) return true;
    final name = open.first;
    for (final candidate in all[name]!) {
      if (candidate.problem != null) continue;
      final next = {...chosen, name: candidate};
      final isPossible = next.values.every(
        (one) => one.needs.entries.every(
          (need) => switch (next[need.key]) {
            null => true,
            final other => need.value.contains(other.version),
          },
        ),
      );
      if (!isPossible) continue;
      final rest = {
        for (final one in next.values) ...one.needs.keys.cast<String>(),
      }..removeWhere(next.containsKey);
      if (fits(next, rest.toList())) return true;
    }
    return false;
  }

  return fits({}, ['app']);
}

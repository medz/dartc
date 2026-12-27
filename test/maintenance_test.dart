/// Tests which maintenance branches tool/maintenance.dart keeps.
library;

import 'package:test/test.dart';

import '../tool/maintenance.dart';

List<Release> _releases(Map<String, String> tags) => [
  for (final MapEntry(key: tag, value: date) in tags.entries)
    ?release(tag, DateTime.parse('${date}T00:00:00Z')),
];

DateTime _day(String date) => DateTime.parse('${date}T00:00:00Z');

void main() {
  final releases = _releases({
    'v0.9.0': '2027-01-01',
    'v0.9.1': '2027-01-02',
    'v0.10.0': '2027-02-01',
    'v1.0.0': '2027-03-01',
    'v1.1.0': '2027-04-01',
    'v2.0.0': '2027-05-01',
    'v2.0.1': '2027-05-02',
    'v3.0.0-dev.1': '2027-06-01',
    'nightly-2027-06-02': '2027-06-02',
  });

  test('reads only releases and maintenance branches', () {
    expect(releases, hasLength(7));
    expect(lineOf('v0.9'), (major: 0, minor: 9));
    for (final other in ['main', 'v0.9.2', 'v0.9.x', 'release/0.9', 'x/v0.9']) {
      expect(lineOf(other), isNull);
    }
  });

  test('takes the last patch of a line', () {
    expect(lastOf((major: 0, minor: 9), releases)!.tag, 'v0.9.1');
    expect(lastOf((major: 0, minor: 8), releases), isNull);
  });

  test('ends a line after the first release of the next', () {
    DateTime? end(int major, int minor) =>
        endOf((major: major, minor: minor), releases);
    expect(end(0, 9), _day('2027-03-01'));
    expect(end(0, 10), _day('2027-03-29'));
    expect(end(1, 0), _day('2027-05-27'));
    expect(end(1, 1), _day('2027-11-01'));
    expect(end(2, 0), isNull);
  });

  test('takes a fix of a line up, past what a label skips', () {
    final releases = _releases({
      'v0.8.0': '2027-01-01',
      'v0.9.0': '2027-02-01',
      'v0.10.0': '2027-03-01',
    });
    const eight = (major: 0, minor: 8), nine = (major: 0, minor: 9);
    String? next(
      Line from, {
      Set<String> skipped = const {},
      Set<Line> branches = const {eight},
      String now = '2027-03-10',
    }) => nextOf(
      from,
      releases,
      branches: branches,
      skipped: skipped,
      now: _day(now),
    );

    expect(next(eight), '0.9');
    expect(next(nine), 'main');
    // It fits 0.9 and not main.
    expect(next(nine, skipped: {'main'}), isNull);
    expect(next(eight, skipped: {'0.9'}), 'main');
    expect(next(eight, skipped: {'0.9', 'main'}), isNull);
    // 0.9 has ended, and 0.10 has no branch until it needs one.
    expect(next(eight, now: '2027-04-01'), 'main');
    expect(next(nine, branches: {(major: 0, minor: 10)}), '0.10');
  });

  test('leaves what prepares a release or changes only workflows', () {
    expect(upkeep(['CHANGELOG.md', 'pub/dartc/pubspec.yaml']), isTrue);
    expect(upkeep(['.github/workflows/ci.yml']), isTrue);
    expect(upkeep(['lib/a.dart', 'changes/a.md']), isFalse);
  });
}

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
    expect(lineOf('release/0.9'), (major: 0, minor: 9));
    for (final other in ['main', 'release/0.9.2', 'release/next', 'v0.9']) {
      expect(lineOf(other), isNull);
    }
    expect(lineOf('x/release/0.9'), isNull);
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
}

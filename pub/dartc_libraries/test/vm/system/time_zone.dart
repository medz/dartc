import 'package:dartc_libraries/system/system.dart';
import 'package:test/test.dart';

int _utc(int year, int month, int day, [int hour = 0]) =>
    DateTime.utc(year, month, day, hour).millisecondsSinceEpoch ~/ 1000;

/// The offset in hours and the name one second before [time] and at it.
List<Object> _around(TimeZone zone, int time) => [
  for (final at in [time - 1, time]) ...[
    zone.offsetAt(at) / 3600,
    zone.nameAt(at),
  ],
];

TimeZone _file(String name) {
  final (bytes, length) = readSystemFile('/usr/share/zoneinfo/$name')!;
  return ZoneFile.parse(bytes, length)!;
}

void main() {
  test('a zone file tells the time before and after each change', () {
    final berlin = _file('Europe/Berlin');
    const summer = [1.0, 'CET', 2.0, 'CEST'];
    const winter = [2.0, 'CEST', 1.0, 'CET'];
    expect(_around(berlin, _utc(2024, 3, 31, 1)), summer);
    expect(_around(berlin, _utc(2024, 10, 27, 1)), winter);
    // After the last change that the file lists, its rule holds.
    expect(_around(berlin, _utc(2100, 3, 28, 1)), summer);
    expect(_around(berlin, _utc(2100, 10, 31, 1)), winter);
    // Before the first, the first type does: the mean time of Berlin.
    expect(berlin.nameAt(_utc(1800, 1, 1)), 'LMT');
    expect(berlin.offsetAt(_utc(1800, 1, 1)), 53 * 60 + 28);
  });

  test('summer passes the end of the year in the south', () {
    final sydney = _file('Australia/Sydney');
    expect(_around(sydney, _utc(2090, 10, 1) - 8 * 3600), [
      10.0,
      'AEST',
      11.0,
      'AEDT',
    ]);
    expect(sydney.nameAt(_utc(2091, 1, 1)), 'AEDT');
  });

  test('POSIX describes zones in all its forms', () {
    TimeZone zone(String text) => ZoneRule.parse(text)!;
    expect(zone('UTC0').offsetAt(0), 0);
    expect(zone('<+0530>-5:30').offsetAt(0), 19800);
    expect(zone('<+0530>-5:30').nameAt(0), '+0530');
    expect(_around(zone('EST5EDT'), _utc(2024, 3, 10, 7)), [
      -5.0,
      'EST',
      -4.0,
      'EDT',
    ]);
    // Day 60 without leap days is always March 1, and day 59 with them is
    // February 29 or March 1.
    for (final year in [2023, 2024]) {
      expect(_around(zone('AAA0BBB,J60/0,J300'), _utc(year, 3, 1)), [
        0.0,
        'AAA',
        1.0,
        'BBB',
      ]);
    }
    expect(zone('AAA0BBB,59/0,300').nameAt(_utc(2024, 2, 29)), 'BBB');
    // Hours can be negative or beyond a day.
    expect(
      _around(zone('<-02>2<-01>,M3.5.0/-1,M10.5.0/0'), _utc(2024, 3, 31, 1)),
      [-2.0, '-02', -1.0, '-01'],
    );
  });

  _refusals();

  test('a file that is no zone file is none', () {
    final (bytes, length) = readSystemFile('/etc/hosts')!;
    expect(ZoneFile.parse(bytes, length), isNull);
    expect(readSystemFile('/no/such/file'), isNull);
  });
}

void _refusals() {
  test('text that is not of POSIX describes no zone', () {
    expect(
      ZoneRule.parse('AAA+1:02:03BBB-4,59/25,300/-1:30')!
          .offsetAt(_utc(2024, 1, 1)),
      -3723,
    );
    for (final text in [
      '',
      'AB1',
      'Europe/Berlin',
      'CET-1CEST,M3',
      'CET',
      '<>5',
      '<+05 5',
      'CET-1234',
      'CET-1:',
      'EST5EDT-',
      'EST5EDT,J60',
      'EST5EDT,M3.2.0,M11.1.0,',
      'EST5EDT,M3.2.10,M11.1.0',
      'EST5EDT,M3.2.0/,M11.1.0',
    ]) {
      expect(ZoneRule.parse(text), isNull, reason: text);
    }
  });
}

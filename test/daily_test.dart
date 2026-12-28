/// Tests what tool/daily.dart tells of a day.
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../tool/daily_record.dart';

/// A day on which dartc took [share] of the time that the SDK takes for one
/// build, and [peak] MiB.
DailyRecord _day(
  double share, {
  String sdk = '3.14.0',
  String cpu = 'a processor',
  int peak = 100,
}) => .new('2026-12-26T04:17', 'abc1234', sdk, cpu, {
  'compile xml': {'seconds': (share * 4, 4), 'peak': (peak << 20, 200 << 20)},
});

List<double> _worse(List<double> before, double now) => [
  for (final worse in worseThan([for (final b in before) _day(b)], _day(now)))
    worse.before,
];

void main() {
  test('a tenth more than the day before is worse', () {
    expect(_worse([], 9), isEmpty);
    expect(_worse([1], 1.09), isEmpty);
    expect(_worse([1], 1.11), [1]);
  });

  test('one lucky day is no measure', () {
    expect(_worse([1, 1, 0.5, 1, 1], 1.05), isEmpty);
  });

  test('a loss stays until it is won back', () {
    expect(_worse([1, 1, 1, 1.2, 1.2, 1.2, 1.2], 1.2), [1]);
    expect(_worse([1, 1, 1, 1.2, 1.2, 1.2, 1.2], 1), isEmpty);
  });

  test('small steps add up', () {
    expect(_worse([1, 1, 1, 1.05, 1.05, 1.05], 1.11), [1]);
  });

  test('a loss after a gain counts', () {
    expect(_worse([1, 1, 1, 0.7, 0.7, 0.7], 0.9), [0.7]);
  });

  test('two weeks count', () {
    expect(_worse([1, 1, 1, for (var i = 0; i < 14; i++) 2], 2), isEmpty);
  });

  test('days with another SDK do not count', () {
    expect(worseThan([_day(1, sdk: '3.13.0')], _day(2)), isEmpty);
  });

  test('time is compared on the same processor, memory on all', () {
    final before = [_day(1, cpu: 'another'), _day(2)];
    expect(worseThan(before, _day(2)), isEmpty);
    expect(worseThan(before, _day(2.5)).single.before, 2);
    final today = _day(9, cpu: 'a new one', peak: 120);
    expect(worseThan(before, today).single.measure, 'peak');
  });

  test('a program that is new is not compared', () {
    final before = DailyRecord('', '', '3.14.0', '', {});
    expect(worseThan([before], _day(2)), isEmpty);
  });

  test('memory is compared without the SDK', () {
    final before = _day(1, peak: 100), today = _day(1, peak: 120);
    expect(
      dailyReport(worseThan([before], today), [], today),
      contains('| compile xml | peak | 100 MiB | 120 MiB |'),
    );
  });

  test('less than 2 MiB more memory is not told', () {
    final before = [_day(1, peak: 2)];
    expect(worseThan(before, _day(1, peak: 3)), isEmpty);
    expect(worseThan(before, _day(1, peak: 4)).single.measure, 'peak');
  });

  test('a record is what its text says', () {
    final record = _day(0.75), text = jsonEncode(record);
    final read = DailyRecord.fromJson(jsonDecode(text) as Map<String, Object?>);
    expect(jsonEncode(read), text);
    expect(read.level('compile xml', 'seconds'), 0.75);
  });

  test('a report says what is worse, and is empty when nothing is', () {
    final today = _day(1.5);
    expect(dailyReport([], [], today), isEmpty);
    expect(
      dailyReport(worseThan([_day(1)], today), [], today),
      allOf(
        contains('| compile xml | seconds | 1.00 | 1.50 |'),
        contains('| xml | 6.00, 4.00 | 100, 200 |'),
      ),
    );
    expect(
      dailyReport([], ['xml prints something else'], today),
      contains('- xml prints something else'),
    );
  });
}

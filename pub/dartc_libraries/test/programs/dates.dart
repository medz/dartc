void main() {
  _calendar();
  _overflow();
  _parsing();
  _refusals();
  _arithmetic();
  _local();
}

void _calendar() {
  final landing = DateTime.utc(1969, 7, 20, 20, 18, 4);
  assert('$landing' == '1969-07-20 20:18:04.000Z');
  assert(landing.toIso8601String() == '1969-07-20T20:18:04.000Z');
  assert(landing.weekday == DateTime.sunday && landing.month == DateTime.july);
  assert(landing.millisecondsSinceEpoch == -14182916000);
  // Every day of the calendar once, and the parts it has.
  var days = DateTime.utc(1896, 1, 1).millisecondsSinceEpoch ~/ 86400000;
  var weekday = DateTime.wednesday;
  for (var year = 1896; year <= 2104; year++) {
    final isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    for (final (index, length) in [
      31,
      isLeap ? 29 : 28,
      31,
      30,
      31,
      30,
      31,
      31,
      30,
      31,
      30,
      31,
    ].indexed) {
      for (var day = 1; day <= length; day++) {
        final date = DateTime.utc(year, index + 1, day);
        assert(date.millisecondsSinceEpoch == days++ * 86400000);
        assert(date.year == year && date.month == index + 1 && date.day == day);
        assert(date.weekday == weekday);
        weekday = weekday % 7 + 1;
      }
    }
  }
  final first = DateTime.utc(-271821, 4, 20);
  assert(first.millisecondsSinceEpoch == -8640000000000000);
  assert('$first' == '-271821-04-20 00:00:00.000Z' && first.day == 20);
  final last = DateTime.utc(275760, 9, 13);
  assert(last.millisecondsSinceEpoch == 8640000000000000);
  assert('$last' == '275760-09-13 00:00:00.000Z');
  assert(last.toIso8601String() == '+275760-09-13T00:00:00.000Z');
  assert('${DateTime.utc(-4, 12, 24)}' == '-0004-12-24 00:00:00.000Z');
  assert(
    '${DateTime.utc(7, 1, 1, 0, 0, 0, 0, 5)}' == '0007-01-01 00:00:00.000005Z',
  );
}

void _overflow() {
  assert(DateTime.utc(2020, 1, 42) == DateTime.utc(2020, 2, 11));
  assert(DateTime.utc(2020, 14, 0) == DateTime.utc(2021, 1, 31));
  assert(DateTime.utc(2020, -11) == DateTime.utc(2019));
  final late = DateTime.utc(2020, 1, 1, 25, -1, 61, -1, -1);
  assert('$late' == '2020-01-02 01:00:00.998999Z');
  // One part may make up for another. 10000 years have 3652425 days.
  assert(DateTime.utc(280000, 1, 1 - 3652425) == DateTime.utc(270000));
}

void _parsing() {
  const texts = {
    '2012-02-27': null,
    '20120227 13:27:00': null,
    '2012-02-27 13:27:00.123456789z': '2012-02-27 13:27:00.123456Z',
    '2012-02-27T14Z': '2012-02-27 14:00:00.000Z',
    '2012-02-27T14+00:00': '2012-02-27 14:00:00.000Z',
    '-123450101 00:00:00 Z': '-12345-01-01 00:00:00.000Z',
    '2002-02-27T14:00:00-0500': '2002-02-27 19:00:00.000Z',
    '20120227T132700,5+11': '2012-02-27 02:27:00.500Z',
    '2020-01-42T00Z': '2020-02-11 00:00:00.000Z',
    '+0810300401T00Z': '81030-04-01 00:00:00.000Z',
  };
  for (final MapEntry(key: text, value: expected) in texts.entries) {
    final date = DateTime.parse(text);
    assert(date.isUtc == (expected != null));
    assert(expected == null || '$date' == expected);
    assert(DateTime.parse('$date') == date);
    assert(DateTime.parse(date.toIso8601String()) == date);
  }
  assert(DateTime.parse('+20120227') == DateTime(2012, 2, 27));
  for (final text in [
    '',
    '2012',
    '2012-2-27',
    '2012-02-27 1',
    '2012-02-27T13:27:00.',
    '12-02-27',
    '2012-02-27 13:27:00 +',
    '2012-02-27x',
    '2012-02-27T13:27Zx',
    '999999-01-01',
  ]) {
    assert(DateTime.tryParse(text) == null);
  }
}

void _refusals() {
  for (final action in <void Function()>[
    () => DateTime.fromMillisecondsSinceEpoch(8640000000000001),
    () => DateTime.fromMicrosecondsSinceEpoch(-8640000000000000001),
    () => DateTime.utc(275760, 9, 14),
    () => DateTime.utc(1 << 62),
    () => DateTime.utc(275760, 9, 13).add(const Duration(microseconds: 1)),
  ]) {
    assert(_throws<ArgumentError>(action));
  }
  assert(_throws<FormatException>(() => DateTime.parse('today')));
}

void _arithmetic() {
  final a = DateTime.utc(1989, 11, 9);
  final b = DateTime.utc(1944, 6, 6);
  assert(a.difference(b).inDays == 16592 && a.isAfter(b) && b.isBefore(a));
  assert(a.compareTo(b) > 0 && b.add(a.difference(b)) == a);
  final moved = a.copyWith(month: 13, isUtc: true);
  assert(moved == DateTime.utc(1990, 1, 9));
  final early = DateTime.fromMicrosecondsSinceEpoch(-1, isUtc: true);
  assert(early.millisecond == 999 && early.microsecond == 999);
  assert(early.millisecondsSinceEpoch == -1 && early.year == 1969);
}

void _local() {
  final now = DateTime.now();
  final utc = now.toUtc();
  assert(!now.isUtc && utc.isUtc && now != utc && now.isAtSameMomentAs(utc));
  assert(utc.toLocal() == now && identical(now.toLocal(), now));
  assert(utc.timeZoneName == 'UTC' && utc.timeZoneOffset == Duration.zero);
  assert(now.timeZoneName.isNotEmpty);
  final shown = DateTime.utc(now.year, now.month, now.day, now.hour);
  final hour = utc.add(now.timeZoneOffset);
  assert(shown.day == hour.day && shown.hour == hour.hour);
  assert(
    DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
          now.minute,
          now.second,
          now.millisecond,
          now.microsecond,
        ) ==
        now,
  );
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}

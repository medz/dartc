/// The Gregorian calendar, which also holds for the time before its use.
library;

/// [a] divided by the positive [b], rounded down.
int floorDivide(int a, int b) => (a - a % b) ~/ b;

/// The number of days from 1970-01-01 to a date. The [month] and the [day] may
/// be out of range. The year is counted from March, so that the leap day is
/// the last one.
int daysOf(int year, int month, int day) {
  final months = 12 * year + month - 3;
  final years = floorDivide(months, 12);
  return 365 * years +
      floorDivide(years, 4) -
      floorDivide(years, 100) +
      floorDivide(years, 400) +
      // The days before a month grow by 153 in five months.
      (153 * (months % 12) + 2) ~/ 5 +
      day -
      719469;
}

/// The date that [daysOf] turns into [days].
(int year, int month, int day) dateOf(int days) {
  final fromMarch = days + 719468;
  // The calendar repeats after 400 years.
  final cycle = floorDivide(fromMarch, 146097);
  final inCycle = fromMarch % 146097;
  final years =
      (inCycle - inCycle ~/ 1460 + inCycle ~/ 36524 - inCycle ~/ 146096) ~/ 365;
  final inYear = inCycle - (365 * years + years ~/ 4 - years ~/ 100);
  final month = (5 * inYear + 2) ~/ 153;
  final day = inYear - (153 * month + 2) ~/ 5 + 1;
  final year = 400 * cycle + years;
  return month < 10 ? (year, month + 3, day) : (year + 1, month - 9, day);
}

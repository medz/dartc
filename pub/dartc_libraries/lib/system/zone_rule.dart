part of 'system.dart';

/// A rule for all years, in the format of the TZ variable of POSIX with the
/// extension of RFC 9636 to hours beyond a day.
final class ZoneRule._(
  final FixedZone _standard,
  final FixedZone _summer,
  final _YearDay _start,
  final _YearDay _end,
) implements TimeZone {
  /// The zone that [text] describes, such as `CET-1CEST,M3.5.0,M10.5.0/3`, or
  /// null if it is none.
  static TimeZone? parse(String text) {
    final match = _format.firstMatch(text);
    if (match == null) return null;
    final standard = FixedZone(-_seconds(match[2]!), _name(match[1]!));
    final summer = match[3];
    if (summer == null) return standard;
    final offset = match[4];
    return ZoneRule._(
      standard,
      FixedZone(
        offset == null ? standard.offset + 3600 : -_seconds(offset),
        _name(summer),
      ),
      // Without a rule, that of the United States holds.
      _YearDay.parse(match[5] ?? 'M3.2.0'),
      _YearDay.parse(match[6] ?? 'M11.1.0'),
    );
  }

  static final _format = () {
    const name = '([A-Za-z]{3,}|<[-+A-Za-z0-9]+>)';
    const time = r'[-+]?\d{1,3}(?::\d{1,2}){0,2}';
    const day = '((?:J?\\d+|M\\d+\\.\\d\\.\\d)(?:/$time)?)';
    return RegExp('^$name($time)(?:$name($time)?(?:,$day,$day)?)?\$');
  }();

  static String _name(String text) =>
      text.startsWith('<') ? text.substring(1, text.length - 1) : text;

  /// The seconds in `hh[:mm[:ss]]` with a sign before them.
  static int _seconds(String text) {
    var total = 0;
    var unit = 3600;
    for (final part in text.replaceFirst(RegExp('^[-+]'), '').split(':')) {
      total += int.parse(part) * unit;
      unit ~/= 60;
    }
    return text.startsWith('-') ? -total : total;
  }

  @override
  int offsetAt(int time) => _zoneAt(time).offset;

  @override
  String nameAt(int time) => _zoneAt(time).name;

  FixedZone _zoneAt(int time) {
    final year = _yearOf(time + _standard.offset);
    final start = _start.inYear(year) - _standard.offset;
    final end = _end.inYear(year) - _summer.offset;
    final isSummer = start < end
        ? start <= time && time < end
        : start <= time || time < end;
    return isSummer ? _summer : _standard;
  }
}

/// A day of every year and the seconds from its start.
final class _YearDay(
  /// The month, or 0 if [_day] counts from the start of the year.
  final int _month,
  final int _week,
  final int _day,
  final int _seconds, {

  /// Whether [_day] counts from 1 and never counts February 29.
  final bool _skipsLeapDay = false,
}) {
  factory parse(String text) {
    final [day, ...time] = text.split('/');
    final seconds = time.isEmpty ? 2 * 3600 : ZoneRule._seconds(time.single);
    if (day.startsWith('M')) {
      final [month, week, weekday] = [
        for (final part in day.substring(1).split('.')) int.parse(part),
      ];
      return _YearDay(month, week, weekday, seconds);
    }
    return day.startsWith('J')
        ? _YearDay(
            0,
            0,
            int.parse(day.substring(1)) - 1,
            seconds,
            skipsLeapDay: true,
          )
        : _YearDay(0, 0, int.parse(day), seconds);
  }

  /// The local time in [year], in seconds from the start of 1970.
  int inYear(int year) {
    final int day;
    if (_month == 0) {
      final skipped = _skipsLeapDay && _day >= 59 && _isLeap(year) ? 1 : 0;
      day = _daysBefore(year, 1) + _day + skipped;
    } else {
      final first = _daysBefore(year, _month);
      // 1970 began on a Thursday.
      final earliest = first + (_day - (first + 4)) % 7;
      final next = _daysBefore(year, _month + 1);
      var last = earliest + 7 * (_week - 1);
      while (last >= next) {
        last -= 7;
      }
      day = last;
    }
    return day * 86400 + _seconds;
  }
}

int _floor(int value, int divisor) => (value - value % divisor) ~/ divisor;

bool _isLeap(int year) => year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

/// The days from the start of 1970 to that of [month] in [year].
int _daysBefore(int year, int month) {
  // Years that start in March have their leap day at the end.
  final shifted = (month + 9) % 12;
  final counted = year + (month > 12 ? 1 : 0) - (shifted >= 10 ? 1 : 0);
  final leaps =
      _floor(counted, 4) - _floor(counted, 100) + _floor(counted, 400);
  return counted * 365 + leaps + (153 * shifted + 2) ~/ 5 - 719468;
}

/// The year of a local [time] in seconds from the start of 1970.
int _yearOf(int time) {
  final days = _floor(time, 86400);
  var year = 1970 + days ~/ 366;
  while (_daysBefore(year + 1, 1) <= days) {
    year++;
  }
  while (_daysBefore(year, 1) > days) {
    year--;
  }
  return year;
}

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
  static TimeZone? parse(String text) => _RuleReader(text).read();

  @override
  int offsetAt(int time) => _zoneAt(time).offset;

  @override
  String nameAt(int time) => _zoneAt(time).name;

  FixedZone _zoneAt(int time) {
    final (year, _, _) = dateOf(floorDivide(time + _standard.offset, 86400));
    final start = _start.inYear(year) - _standard.offset;
    final end = _end.inYear(year) - _summer.offset;
    final isSummer = start < end
        ? start <= time && time < end
        : start <= time || time < end;
    return isSummer ? _summer : _standard;
  }
}

/// A day of every year and the seconds from its start.
final class const _YearDay(
  /// The month, or 0 if [_day] counts from the start of the year.
  final int _month,
  final int _week,
  final int _day,
  final int _seconds, {

  /// Whether [_day] counts from 1 and never counts February 29.
  final bool _skipsLeapDay = false,
}) {
  /// The local time in [year], in seconds from the start of 1970.
  int inYear(int year) {
    final int day;
    if (_month == 0) {
      // From March on, a day that skips the leap day counts from there.
      day = _skipsLeapDay && _day >= 59
          ? daysOf(year, 3, _day - 58)
          : daysOf(year, 1, _day + 1);
    } else {
      final first = daysOf(year, _month, 1);
      // 1970 began on a Thursday.
      final earliest = first + (_day - (first + 4)) % 7;
      final next = daysOf(year, _month + 1, 1);
      var last = earliest + 7 * (_week - 1);
      while (last >= next) {
        last -= 7;
      }
      day = last;
    }
    return day * 86400 + _seconds;
  }
}

/// Reads the text of a [ZoneRule]. It is no regular expression, which every
/// program that shows a date would carry.
final class _RuleReader(final String _text) {
  var _at = 0;

  bool _take(int unit) {
    if (_at == _text.length || _text.codeUnitAt(_at) != unit) return false;
    _at++;
    return true;
  }

  TimeZone? read() {
    final name = _name();
    final west = name == null ? null : _time();
    if (west == null) return null;
    final standard = FixedZone(-west, name!);
    if (_at == _text.length) return standard;
    final summer = _name();
    if (summer == null) return null;
    final offset = _time();
    // Without a rule, that of the United States holds.
    var start = const _YearDay(3, 2, 0, _twoHours);
    var end = const _YearDay(11, 1, 0, _twoHours);
    if (_take(0x2c)) {
      final first = _day();
      if (first == null || !_take(0x2c)) return null;
      final second = _day();
      if (second == null) return null;
      start = first;
      end = second;
    }
    if (_at != _text.length) return null;
    return ZoneRule._(
      standard,
      FixedZone(offset == null ? standard.offset + 3600 : -offset, summer),
      start,
      end,
    );
  }

  static const _twoHours = 2 * 3600;

  /// Three or more letters, or letters, digits and signs between `<` and `>`.
  String? _name() {
    final isQuoted = _take(0x3c);
    final start = _at;
    while (_at < _text.length) {
      final unit = _text.codeUnitAt(_at);
      final isLetter = (unit | 0x20) - 0x61 >= 0 && (unit | 0x20) - 0x61 < 26;
      if (!isLetter &&
          !(isQuoted && (_isDigit(unit) || unit == 0x2b || unit == 0x2d))) {
        break;
      }
      _at++;
    }
    final name = _text.substring(start, _at);
    if (isQuoted) return name.isNotEmpty && _take(0x3e) ? name : null;
    return name.length >= 3 ? name : null;
  }

  static bool _isDigit(int unit) => unit ^ 0x30 <= 9;

  /// A number of one to [most] digits.
  int? _number(int most) {
    final start = _at;
    var value = 0;
    while (_at < _text.length &&
        _at - start < most &&
        _isDigit(_text.codeUnitAt(_at))) {
      value = 10 * value + (_text.codeUnitAt(_at++) ^ 0x30);
    }
    return _at == start ? null : value;
  }

  /// The seconds in `hh[:mm[:ss]]` with an optional sign before them, or null
  /// with nothing taken.
  int? _time() {
    final start = _at;
    final isNegative = _take(0x2d);
    if (!isNegative) _take(0x2b);
    var total = _number(3);
    if (total == null) {
      _at = start;
      return null;
    }
    total *= 3600;
    for (var unit = 60; unit > 0 && _take(0x3a); unit ~/= 60) {
      final part = _number(2);
      if (part == null) {
        _at = start;
        return null;
      }
      total = total! + part * unit;
    }
    return isNegative ? -total! : total;
  }

  /// `Mm.w.d`, `Jn` or `n`, then an optional `/` and a time.
  _YearDay? _day() {
    var month = 0;
    var week = 0;
    var skipsLeapDay = false;
    int? day;
    if (_take(0x4d)) {
      final value = _number(9);
      if (value == null || !_take(0x2e)) return null;
      month = value;
      final ordinal = _number(1);
      if (ordinal == null || !_take(0x2e)) return null;
      week = ordinal;
      day = _number(1);
    } else {
      skipsLeapDay = _take(0x4a);
      day = _number(9);
      if (day != null && skipsLeapDay) day--;
    }
    if (day == null) return null;
    final seconds = _take(0x2f) ? _time() : _twoHours;
    return seconds == null
        ? null
        : _YearDay(month, week, day, seconds, skipsLeapDay: skipsLeapDay);
  }
}

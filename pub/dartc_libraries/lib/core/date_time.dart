part of 'core.dart';

class DateTime implements Comparable<DateTime> {
  static const int monday = 1;
  static const int tuesday = 2;
  static const int wednesday = 3;
  static const int thursday = 4;
  static const int friday = 5;
  static const int saturday = 6;
  static const int sunday = 7;
  static const int daysPerWeek = 7;
  static const int january = 1;
  static const int february = 2;
  static const int march = 3;
  static const int april = 4;
  static const int may = 5;
  static const int june = 6;
  static const int july = 7;
  static const int august = 8;
  static const int september = 9;
  static const int october = 10;
  static const int november = 11;
  static const int december = 12;
  static const int monthsPerYear = 12;

  /// The local time, or null for UTC.
  final _LocalTime? _zone;

  /// Microseconds since the start of 1970 in UTC.
  final int microsecondsSinceEpoch;

  DateTime(
    int year, [
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]) : this._at(
         year,
         month,
         day,
         hour,
         minute,
         second,
         millisecond,
         microsecond,
         const _LocalTime(),
       );
  DateTime.utc(
    int year, [
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]) : this._at(
         year,
         month,
         day,
         hour,
         minute,
         second,
         millisecond,
         microsecond,
         null,
       );
  DateTime._at(
    int year,
    int month,
    int day,
    int hour,
    int minute,
    int second,
    int millisecond,
    int microsecond,
    _LocalTime? zone,
  ) : this._(
        _checked(
          _timeOf(
            year,
            month,
            day,
            hour,
            minute,
            second,
            millisecond,
            microsecond,
            zone,
          ),
        ),
        zone,
      );
  DateTime.now() : this._(wallMicroseconds(), const _LocalTime());
  DateTime.timestamp() : this._(wallMicroseconds(), null);
  DateTime.fromMillisecondsSinceEpoch(
    int millisecondsSinceEpoch, {
    bool isUtc = false,
  }) : this._(
         1000 *
             RangeError.checkValueInInterval(
               millisecondsSinceEpoch,
               -_farthest ~/ 1000,
               _farthest ~/ 1000,
               'millisecondsSinceEpoch',
             ),
         _zoneOf(isUtc),
       );
  DateTime.fromMicrosecondsSinceEpoch(
    int microsecondsSinceEpoch, {
    bool isUtc = false,
  }) : this._(_checked(microsecondsSinceEpoch), _zoneOf(isUtc));
  DateTime._(this.microsecondsSinceEpoch, this._zone);

  static _LocalTime? _zoneOf(bool isUtc) => isUtc ? null : const _LocalTime();

  bool get isUtc => _zone == null;

  static DateTime parse(String formattedString) =>
      tryParse(formattedString) ??
      (throw FormatException('Not a date', formattedString));
  static DateTime? tryParse(String formattedString) =>
      _DateReader(formattedString).read();

  static const _perSecond = 1000000;
  static const _perDay = 86400 * _perSecond;

  /// A hundred million days.
  static const _farthest = 100000000 * _perDay;

  static int _checked(int microseconds) => RangeError.checkValueInInterval(
    microseconds,
    -_farthest,
    _farthest,
    'microsecondsSinceEpoch',
  );

  /// Each part may be out of its range and then counts for the next. The
  /// result is out of range if the date is.
  static int _timeOf(
    int year,
    int month,
    int day,
    int hour,
    int minute,
    int second,
    int millisecond,
    int microsecond,
    _LocalTime? zone,
  ) {
    // Carrying first keeps the products small.
    final milliseconds = millisecond + floorDivide(microsecond, 1000);
    final seconds = second + floorDivide(milliseconds, 1000);
    final minutes = minute + floorDivide(seconds, 60);
    final hours = hour + floorDivide(minutes, 60);
    final years = year + floorDivide(month - 1, 12);
    // No day can bring a year this far away back in range.
    if (years.abs() > 1 << 44) return _farthest + 1;
    final days =
        daysOf(years, (month - 1) % 12 + 1, 1) +
        (day - 1) +
        floorDivide(hours, 24);
    if (days.abs() > 100000001) return _farthest + 1;
    final clock = 3600 * (hours % 24) + 60 * (minutes % 60) + seconds % 60;
    final local = 86400 * days + clock;
    final time = zone == null ? local : _timeOfLocal(zone, local);
    return time * _perSecond +
        1000 * (milliseconds % 1000) +
        microsecond % 1000;
  }

  /// The seconds in UTC at which a clock here shows [local]. If it does twice,
  /// this is the first of them. If the clock skips [local], this is when it
  /// would have shown it without the change.
  static int _timeOfLocal(_LocalTime zone, int local) {
    // Changes are further apart, so one of these offsets applies.
    const day = 86400;
    final before = zone.offsetAt(local - day);
    final after = zone.offsetAt(local + day);
    final isAfter =
        zone.offsetAt(local - before) != before &&
        zone.offsetAt(local - after) == after;
    return local - (isAfter ? after : before);
  }

  bool operator ==(Object other) =>
      other is DateTime &&
      microsecondsSinceEpoch == other.microsecondsSinceEpoch &&
      isUtc == other.isUtc;
  int get hashCode => microsecondsSinceEpoch.hashCode;

  bool isBefore(DateTime other) =>
      microsecondsSinceEpoch < other.microsecondsSinceEpoch;
  bool isAfter(DateTime other) =>
      microsecondsSinceEpoch > other.microsecondsSinceEpoch;
  bool isAtSameMomentAs(DateTime other) =>
      microsecondsSinceEpoch == other.microsecondsSinceEpoch;
  int compareTo(DateTime other) =>
      microsecondsSinceEpoch.compareTo(other.microsecondsSinceEpoch);

  DateTime toLocal() =>
      isUtc ? DateTime._(microsecondsSinceEpoch, const _LocalTime()) : this;
  DateTime toUtc() => isUtc ? this : DateTime._(microsecondsSinceEpoch, null);

  DateTime add(Duration duration) => DateTime._(
    _checked(microsecondsSinceEpoch + duration.inMicroseconds),
    _zone,
  );
  DateTime subtract(Duration duration) => DateTime._(
    _checked(microsecondsSinceEpoch - duration.inMicroseconds),
    _zone,
  );
  Duration difference(DateTime other) => Duration(
    microseconds: microsecondsSinceEpoch - other.microsecondsSinceEpoch,
  );

  int get millisecondsSinceEpoch => floorDivide(microsecondsSinceEpoch, 1000);

  int get _seconds => floorDivide(microsecondsSinceEpoch, _perSecond);
  int get _offset => _zone?.offsetAt(_seconds) ?? 0;

  String get timeZoneName => _zone?.nameAt(_seconds) ?? 'UTC';
  Duration get timeZoneOffset => Duration(seconds: _offset);

  /// What a clock here shows, as the time at which one in UTC shows the same.
  int get _local => microsecondsSinceEpoch + _offset * _perSecond;

  int get year => dateOf(floorDivide(_local, _perDay)).$1;
  int get month => dateOf(floorDivide(_local, _perDay)).$2;
  int get day => dateOf(floorDivide(_local, _perDay)).$3;
  int get hour => _local % _perDay ~/ (3600 * _perSecond);
  int get minute => _local % (3600 * _perSecond) ~/ (60 * _perSecond);
  int get second => _local % (60 * _perSecond) ~/ _perSecond;
  int get millisecond => microsecondsSinceEpoch % _perSecond ~/ 1000;
  int get microsecond => microsecondsSinceEpoch % 1000;

  /// 1970-01-01 was a Thursday.
  int get weekday => (floorDivide(_local, _perDay) + 3) % 7 + 1;

  String toString() {
    final (year, rest) = _parts();
    return '${_signed(year, 4)}-${rest.join(' ')}';
  }

  String toIso8601String() {
    final (year, rest) = _parts();
    final isLong = year.abs() > 9999;
    final sign = isLong && year > 0 ? '+' : '';
    return '$sign${_signed(year, isLong ? 6 : 4)}-${rest.join('T')}';
  }

  /// The year, and the text of the other parts of the date and of the time.
  (int, List<String>) _parts() {
    final local = _local;
    final (year, month, day) = dateOf(floorDivide(local, _perDay));
    final clock = local % _perDay;
    final seconds = clock ~/ _perSecond;
    final fraction = clock % _perSecond;
    final micro = fraction % 1000;
    return (
      year,
      [
        '${_padded(month, 2)}-${_padded(day, 2)}',
        '${_padded(seconds ~/ 3600, 2)}:${_padded(seconds ~/ 60 % 60, 2)}'
            ':${_padded(seconds % 60, 2)}.${_padded(fraction ~/ 1000, 3)}'
            '${micro == 0 ? '' : _padded(micro, 3)}${isUtc ? 'Z' : ''}',
      ],
    );
  }

  static String _signed(int number, int width) =>
      '${number < 0 ? '-' : ''}${_padded(number.abs(), width)}';
  static String _padded(int number, int width) =>
      number.toString().padLeft(width, '0');
}

extension DateTimeCopyWith on DateTime {
  DateTime copyWith({
    int? year,
    int? month,
    int? day,
    int? hour,
    int? minute,
    int? second,
    int? millisecond,
    int? microsecond,
    bool? isUtc,
  }) => DateTime._at(
    year ?? this.year,
    month ?? this.month,
    day ?? this.day,
    hour ?? this.hour,
    minute ?? this.minute,
    second ?? this.second,
    millisecond ?? this.millisecond,
    microsecond ?? this.microsecond,
    DateTime._zoneOf(isUtc ?? this.isUtc),
  );
}

/// The local time zone, as a `DateTime` holds it. Its rules are read, and a
/// program carries them, only if a `DateTime` asks about a time.
final class const _LocalTime() {
  int offsetAt(int time) => localTimeZone.offsetAt(time);
  String nameAt(int time) => localTimeZone.nameAt(time);
}

/// Reads the forms of ISO 8601 that `DateTime.parse` lists.
final class _DateReader {
  final String _text;
  int _at = 0;

  _DateReader(this._text);

  bool get _isDone => _at == _text.length;

  bool _take(int unit) {
    if (_isDone || _text.codeUnitAt(_at) != unit) return false;
    _at++;
    return true;
  }

  /// 1 or -1 for a sign, which is taken, or 0.
  int _sign() => _take(0x2b)
      ? 1
      : _take(0x2d)
      ? -1
      : 0;

  /// How many digits follow.
  int _digits() {
    var end = _at;
    while (end < _text.length && _text.codeUnitAt(end) ^ 0x30 <= 9) {
      end++;
    }
    return end - _at;
  }

  int _number(int digits) {
    var value = 0;
    for (final end = _at + digits; _at < end; _at++) {
      value = 10 * value + (_text.codeUnitAt(_at) ^ 0x30);
    }
    return value;
  }

  /// Two digits after an optional [separator], or null with nothing taken.
  int? _pair(int separator) {
    final start = _at;
    _take(separator);
    if (_digits() >= 2) return _number(2);
    _at = start;
    return null;
  }

  DateTime? read() {
    final sign = _sign();
    // Without separators, the last four digits are the month and the day.
    final digits = _digits();
    final yearDigits = digits > 6 ? digits - 4 : digits;
    if (yearDigits < 4 || yearDigits > 6) return null;
    final year = _number(yearDigits) * (sign < 0 ? -1 : 1);
    final month = _pair(0x2d);
    final day = _pair(0x2d);
    if (month == null || day == null) return null;

    var hour = 0;
    var minute = 0;
    var second = 0;
    var microsecond = 0;
    int? offset;
    if (!_isDone) {
      if (!_take(0x54) && !_take(0x20) || _digits() < 2) return null;
      hour = _number(2);
      if (_pair(0x3a) case final minutes?) {
        minute = minutes;
        if (_pair(0x3a) case final seconds?) {
          second = seconds;
          final fraction = _fraction();
          if (fraction == null) return null;
          microsecond = fraction;
        }
      }
      if (!_isDone) {
        offset = _offset();
        if (offset == null || !_isDone) return null;
      }
    }
    final zone = DateTime._zoneOf(offset != null);
    final time = DateTime._timeOf(
      year,
      month,
      day,
      hour,
      minute - (offset ?? 0),
      second,
      0,
      microsecond,
      zone,
    );
    return time.abs() > DateTime._farthest ? null : DateTime._(time, zone);
  }

  /// The microseconds after a point or a comma, or zero without one. Digits
  /// after the sixth are dropped.
  int? _fraction() {
    if (!_take(0x2e) && !_take(0x2c)) return 0;
    final digits = _digits();
    if (digits == 0) return null;
    final used = digits < 6 ? digits : 6;
    var value = _number(used);
    for (var i = used; i < 6; i++) {
      value *= 10;
    }
    _at += digits - used;
    return value;
  }

  /// The minutes east of UTC.
  int? _offset() {
    _take(0x20);
    if (_take(0x5a) || _take(0x7a)) return 0;
    final sign = _sign();
    if (sign == 0 || _digits() < 2) return null;
    final hours = _number(2);
    return sign * (60 * hours + (_pair(0x3a) ?? 0));
  }
}

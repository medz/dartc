part of 'io.dart';

/// Dates as HTTP writes them.
class HttpDate() {
  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  static const _months = 'JanFebMarAprMayJunJulAugSepOctNovDec';

  /// The date in the form `Thu, 01 Jan 1970 00:00:00 GMT`.
  static String format(DateTime date) {
    final utc = date.toUtc();
    String two(int number) => '$number'.padLeft(2, '0');
    final day = _days[utc.weekday - 1].substring(0, 3);
    final month = _months.substring(utc.month * 3 - 3, utc.month * 3);
    final year = '${utc.year}'.padLeft(4, '0');
    return '$day, ${two(utc.day)} $month $year '
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} GMT';
  }

  /// Reads what [format] writes, and the older forms
  /// `Thursday, 1-Jan-1970 00:00:00 GMT` and `Thu Jan  1 00:00:00 1970`.
  static DateTime parse(String date) =>
      _tryParse(date) ?? (throw HttpException('Invalid HTTP date $date'));

  static DateTime? _tryParse(String date) {
    final comma = date.indexOf(',');
    if (comma < 0) return _parseC(date);
    final day = date.substring(0, comma);
    final isShort = _days.any((name) => name.substring(0, 3) == day);
    if (!isShort && !_days.contains(day)) return null;
    final separator = isShort ? ' ' : '-';
    final parts = date.substring(comma + 1).split(' ');
    if (parts case ['', ...final middle, final time, 'GMT']) {
      final numbers = middle.join(' ').split(separator);
      if (numbers case [final day, final month, final year]) {
        return _dateOf(year, month, day, time);
      }
    }
    return null;
  }

  /// The form of `asctime` in C, which fills the day with a space.
  static DateTime? _parseC(String date) {
    final parts = date.split(' ');
    if (parts.length == 6 && parts[2].isEmpty) parts.removeAt(2);
    if (parts
        case [final day, final month, final number, final time, final year]
        when _days.any((name) => name.substring(0, 3) == day)) {
      return _dateOf(year, month, number, time);
    }
    return null;
  }

  static DateTime? _dateOf(String year, String month, String day, String time) {
    final place = month.length == 3 ? _months.indexOf(month) : -1;
    if (place < 0 || place % 3 != 0) return null;
    final parts = time.split(':');
    if (parts.length != 3 || year.length != 4) return null;
    return _checkedDate(
      _digits(year),
      place ~/ 3 + 1,
      _digits(day),
      _digits(parts[0]),
      _digits(parts[1]),
      _digits(parts[2]),
    );
  }

  /// Null if a part is no number or a day or time does not exist.
  static DateTime? _checkedDate(
    int? year,
    int month,
    int? day,
    int? hour,
    int? minute,
    int? second,
  ) {
    if (year == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }
    final date = DateTime.utc(year, month, day, hour, minute, second);
    return date.day == day && date.month == month ? date : null;
  }

  /// A number of one to four digits.
  static int? _digits(String text) {
    if (text.isEmpty || text.length > 4) return null;
    var number = 0;
    for (final unit in text.codeUnits) {
      final digit = unit ^ 0x30;
      if (digit > 9) return null;
      number = number * 10 + digit;
    }
    return number;
  }
}

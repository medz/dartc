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
  external final bool isUtc;
  external DateTime(
    int year, [
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]);
  external DateTime.utc(
    int year, [
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]);
  external DateTime.now();
  external DateTime.timestamp();
  external DateTime._nowUtc();
  external static DateTime parse(String formattedString);
  external static DateTime? tryParse(String formattedString);
  external DateTime.fromMillisecondsSinceEpoch(
    int millisecondsSinceEpoch, {
    bool isUtc = false,
  });
  external DateTime.fromMicrosecondsSinceEpoch(
    int microsecondsSinceEpoch, {
    bool isUtc = false,
  });
  external bool operator ==(Object other);
  external int get hashCode;
  external bool isBefore(DateTime other);
  external bool isAfter(DateTime other);
  external bool isAtSameMomentAs(DateTime other);
  external int compareTo(DateTime other);
  external DateTime toLocal();
  external DateTime toUtc();
  external String toString();
  external String toIso8601String();
  external DateTime add(Duration duration);
  external DateTime subtract(Duration duration);
  external Duration difference(DateTime other);
  external DateTime._internal(
    int year,
    int month,
    int day,
    int hour,
    int minute,
    int second,
    int millisecond,
    int microsecond,
    bool isUtc,
  );
  external DateTime._now();
  external int get millisecondsSinceEpoch;
  external int get microsecondsSinceEpoch;
  external String get timeZoneName;
  external Duration get timeZoneOffset;
  external int get year;
  external int get month;
  external int get day;
  external int get hour;
  external int get minute;
  external int get second;
  external int get millisecond;
  external int get microsecond;
  external int get weekday;
}

extension DateTimeCopyWith on DateTime {
  external DateTime copyWith({
    int? year,
    int? month,
    int? day,
    int? hour,
    int? minute,
    int? second,
    int? millisecond,
    int? microsecond,
    bool? isUtc,
  });
}

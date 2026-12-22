part of 'core.dart';

class Duration implements Comparable<Duration> {
  static const int microsecondsPerMillisecond = 1000;
  static const int millisecondsPerSecond = 1000;
  static const int secondsPerMinute = 60;
  static const int minutesPerHour = 60;
  static const int hoursPerDay = 24;
  static const int microsecondsPerSecond =
      microsecondsPerMillisecond * millisecondsPerSecond;
  static const int microsecondsPerMinute =
      microsecondsPerSecond * secondsPerMinute;
  static const int microsecondsPerHour = microsecondsPerMinute * minutesPerHour;
  static const int microsecondsPerDay = microsecondsPerHour * hoursPerDay;
  static const int millisecondsPerMinute =
      millisecondsPerSecond * secondsPerMinute;
  static const int millisecondsPerHour = millisecondsPerMinute * minutesPerHour;
  static const int millisecondsPerDay = millisecondsPerHour * hoursPerDay;
  static const int secondsPerHour = secondsPerMinute * minutesPerHour;
  static const int secondsPerDay = secondsPerHour * hoursPerDay;
  static const int minutesPerDay = minutesPerHour * hoursPerDay;
  static const Duration zero = Duration(seconds: 0);
  external final int inMicroseconds;
  external const Duration({
    int days = 0,
    int hours = 0,
    int minutes = 0,
    int seconds = 0,
    int milliseconds = 0,
    int microseconds = 0,
  });
  external const Duration._microseconds(int duration);
  external Duration operator +(Duration other);
  external Duration operator -(Duration other);
  external Duration operator *(num factor);
  external Duration operator ~/(int quotient);
  external bool operator <(Duration other);
  external bool operator >(Duration other);
  external bool operator <=(Duration other);
  external bool operator >=(Duration other);
  external int get inDays;
  external int get inHours;
  external int get inMinutes;
  external int get inSeconds;
  external int get inMilliseconds;
  external bool operator ==(Object other);
  external int get hashCode;
  external int compareTo(Duration other);
  external String toString();
  external bool get isNegative;
  external Duration abs();
  external Duration operator -();
}

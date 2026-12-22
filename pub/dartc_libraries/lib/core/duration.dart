part of 'core.dart';

/// A span of time in whole microseconds, negative when it points back.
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

  static const Duration zero = Duration();

  final int inMicroseconds;

  const Duration({
    int days = 0,
    int hours = 0,
    int minutes = 0,
    int seconds = 0,
    int milliseconds = 0,
    int microseconds = 0,
  }) : this._(
         days * microsecondsPerDay +
             hours * microsecondsPerHour +
             minutes * microsecondsPerMinute +
             seconds * microsecondsPerSecond +
             milliseconds * microsecondsPerMillisecond +
             microseconds,
       );
  const Duration._(this.inMicroseconds);

  int get inDays => inMicroseconds ~/ microsecondsPerDay;
  int get inHours => inMicroseconds ~/ microsecondsPerHour;
  int get inMinutes => inMicroseconds ~/ microsecondsPerMinute;
  int get inSeconds => inMicroseconds ~/ microsecondsPerSecond;
  int get inMilliseconds => inMicroseconds ~/ microsecondsPerMillisecond;
  bool get isNegative => inMicroseconds < 0;

  Duration operator +(Duration other) =>
      Duration._(inMicroseconds + other.inMicroseconds);
  Duration operator -(Duration other) =>
      Duration._(inMicroseconds - other.inMicroseconds);
  Duration operator *(num factor) =>
      Duration._((inMicroseconds * factor).round());
  Duration operator ~/(int quotient) => Duration._(inMicroseconds ~/ quotient);
  Duration operator -() => Duration._(-inMicroseconds);
  Duration abs() => Duration._(inMicroseconds.abs());

  bool operator <(Duration other) => inMicroseconds < other.inMicroseconds;
  bool operator >(Duration other) => inMicroseconds > other.inMicroseconds;
  bool operator <=(Duration other) => inMicroseconds <= other.inMicroseconds;
  bool operator >=(Duration other) => inMicroseconds >= other.inMicroseconds;
  int compareTo(Duration other) =>
      inMicroseconds.compareTo(other.inMicroseconds);

  bool operator ==(Object other) =>
      other is Duration && other.inMicroseconds == inMicroseconds;
  int get hashCode => inMicroseconds.hashCode;

  /// Hours, minutes, seconds and microseconds as `H:MM:SS.mmmmmm`.
  String toString() {
    // The remainders take the sign of the duration.
    String part(int unit, int limit, int width) =>
        '${(inMicroseconds ~/ unit).remainder(limit).abs()}'.padLeft(
          width,
          '0',
        );
    final sign = isNegative ? '-' : '';
    final minutes = part(microsecondsPerMinute, minutesPerHour, 2);
    final seconds = part(microsecondsPerSecond, secondsPerMinute, 2);
    final rest = part(1, microsecondsPerSecond, 6);
    return '$sign${inHours.abs()}:$minutes:$seconds.$rest';
  }
}

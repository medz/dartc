void main() {
  const long = Duration(days: 1, hours: 8, minutes: 56, seconds: 59);
  assert(
    '${long + const Duration(milliseconds: 30, microseconds: 10)}' ==
        '32:56:59.030010',
  );
  assert('${const Duration(microseconds: -1)}' == '-0:00:00.000001');
  assert('${const Duration(minutes: -61)}' == '-1:01:00.000000');
  const past = Duration(days: -1, hours: -10);
  assert(past.inDays == -1 && past.inHours == -34 && past.inMinutes == -2040);
  assert(past.isNegative && past.abs() == -past && past < Duration.zero);
  assert(const Duration(hours: 26) == const Duration(days: 1, hours: 2));
  assert(
    const Duration(seconds: 3) * 0.5 == const Duration(milliseconds: 1500),
  );
  assert(
    const Duration(microseconds: -7) ~/ 2 == const Duration(microseconds: -3),
  );
  assert(long.hashCode == long.inMicroseconds.hashCode);
  assert(long.compareTo(past) > 0 && past.compareTo(past) == 0);

  final watch = Stopwatch();
  assert(!watch.isRunning && watch.elapsedTicks == 0);
  watch.start();
  assert(watch.isRunning);
  while (watch.elapsedMicroseconds < 20) {}
  watch.stop();
  final ticks = watch.elapsedTicks;
  assert(ticks * 1000000 ~/ watch.frequency == watch.elapsedMicroseconds);
  assert(watch.elapsedTicks == ticks && !watch.isRunning);
  watch.start();
  assert(watch.elapsedTicks >= ticks);
  watch.reset();
  watch.stop();
  assert(watch.elapsedTicks >= 0);
  watch.reset();
  assert(watch.elapsed == Duration.zero);
}

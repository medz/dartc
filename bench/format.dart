String formatBytes(num bytes) => _format(bytes, const [
  (1, 'B'),
  (1 << 10, 'KiB'),
  (1 << 20, 'MiB'),
  (1 << 30, 'GiB'),
  (1 << 40, 'TiB'),
  (1 << 50, 'PiB'),
  (1 << 60, 'EiB'),
]);

String formatTime(num microseconds) => _format(microseconds, const [
  (1, 'µs'),
  (Duration.microsecondsPerMillisecond, 'ms'),
  (Duration.microsecondsPerSecond, 's'),
  (Duration.microsecondsPerMinute, 'min'),
  (Duration.microsecondsPerHour, 'h'),
  (Duration.microsecondsPerDay, 'd'),
]);

String _format(num amount, List<(int, String)> units) {
  var (scale, label) = units.first;
  for (final (nextScale, nextLabel) in units.skip(1)) {
    // Promote a value that would round to the next unit.
    if ((amount / scale * 100).round() < (nextScale ~/ scale) * 100) break;
    scale = nextScale;
    label = nextLabel;
  }
  final digits = (amount / scale).toStringAsFixed(2);
  final number = digits.replaceFirst(RegExp(r'\.?0+$'), '');
  return '$number $label';
}

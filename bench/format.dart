import 'dart:io';

/// The command that runs [program] and tells its peak memory.
List<String> measured(String program, List<String> arguments) => [
  '/usr/bin/time',
  Platform.isMacOS ? '-l' : '-v',
  program,
  ...arguments,
];

/// The peak memory in a [report] of that command: bytes on macOS, KiB on Linux.
int peakBytes(String report) {
  final line = Platform.isMacOS
      ? RegExp(r'(\d+)\s+maximum resident set size')
      : RegExp(r'Maximum resident set size \(kbytes\): (\d+)');
  final count = int.parse(line.firstMatch(report)![1]!);
  return Platform.isMacOS ? count : count * 1024;
}

String formatBytes(num bytes) => _format(bytes, const [
  (1, 'B'),
  (1 << 10, 'KiB'),
  (1 << 20, 'MiB'),
  (1 << 30, 'GiB'),
]);

String formatTime(num microseconds) => _format(microseconds, const [
  (1, 'µs'),
  (Duration.microsecondsPerMillisecond, 'ms'),
  (Duration.microsecondsPerSecond, 's'),
  (Duration.microsecondsPerMinute, 'min'),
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

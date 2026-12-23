part of 'compare.dart';

/// Rotate first position and reverse every other round. Every pair trades
/// places, including both copies of the control.
List<int> _order(int round, int count) {
  final order = List.generate(count, (i) => (round ~/ 2 + i) % count);
  return round.isEven ? order : order.reversed.toList();
}

const _referenceRuns = 16;

/// The time of each launch in order, and the largest peak memory of any.
final class _Sample(List<int> micros, final int rss) {
  final List<int> _micros = [...micros]..sort();

  double get median =>
      (_micros[(_micros.length - 1) ~/ 2] + _micros[_micros.length ~/ 2]) / 2;

  int get spread => _micros.length < 4
      ? _micros.last - _micros.first
      : _micros[_micros.length - 2] - _micros[1];
}

/// One untimed launch checks each answer and pays for signature validation.
List<_Sample> _time(
  List<String> executables,
  List<String> arguments,
  ExpectedOutput expected,
  int runs,
) {
  final micros = [for (final _ in executables) <int>[]];
  final peaks = List.filled(executables.length, 0);
  void check(String executable, ProcessResult result) {
    if (!expected.accepts(result.stdout as String)) {
      throw StateError('$executable printed something else.');
    }
  }

  for (final executable in executables) {
    check(executable, _run(executable, arguments, null));
  }
  for (var round = 0; round < runs; round++) {
    for (final i in _order(round, executables.length)) {
      final [command, ...rest] = measured(executables[i], arguments);
      final watch = Stopwatch()..start();
      final result = _run(command, rest, null);
      watch.stop();
      check(executables[i], result);
      micros[i].add(watch.elapsedMicroseconds);
      peaks[i] = max(peaks[i], peakBytes(result.stderr as String));
    }
  }
  return [for (final (i, times) in micros.indexed) _Sample(times, peaks[i])];
}

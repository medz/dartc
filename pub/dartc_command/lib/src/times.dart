/// How long the parts of a build take.
final class Times() {
  final _watch = Stopwatch()..start();
  final _lines = StringBuffer();
  var _before = 0;

  /// Tells that the part called [name] is over, and the next one starts.
  void end(String name) {
    final now = _watch.elapsedMilliseconds;
    _add(name, now - _before);
    _before = now;
  }

  void _add(String name, int time) =>
      _lines.writeln('${'$time'.padLeft(8)} ms  $name');

  /// All parts and then their sum, each on a line.
  String finish() {
    _add('in all', _before);
    return '$_lines';
  }
}

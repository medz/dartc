import 'common.dart';
import 'shapes.dart';

export 'common.dart' show origin;

final _log = <String>[];
String get edits => _log.join(', ');

String edit(String text) {
  _log.add(text);
  return framed(text, _log.length);
}

/// Keeps every hundredth of [count] objects while others die.
int fill(int count, Shape Function(int) make) {
  final kept = <Shape>[];
  for (var i = 0; i < count; i++) {
    final shape = make(i % 1000);
    if (i % 100 == 0) kept.add(shape);
  }
  return kept.fold(0, (sum, shape) => sum + shape.area.toInt());
}

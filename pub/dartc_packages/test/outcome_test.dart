import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

void main() {
  for (final (named, others, lines) in const [
    (['+ http 1.0.0'], <String>[], ['+ http 1.0.0']),
    (
      ['+ http 1.0.0'],
      ['+ a 1.0.0'],
      ['+ http 1.0.0, with 1 package that it needs'],
    ),
    (
      ['+ http 1.0.0', '- yaml'],
      ['+ a 1.0.0', '- b'],
      ['+ http 1.0.0', '- yaml', 'with 2 packages that they need'],
    ),
    (<String>[], ['- b', '- a'], ['2 packages that others need changed.']),
    (<String>[], <String>[], <String>[]),
  ]) {
    test('the user reads $lines', () {
      final outcome = Outcome(
        named: named,
        others: others,
        newer: const [],
        count: 1,
        isFirst: false,
      );
      expect(outcome.lines, lines);
      expect(outcome.total, '1 package is installed.');
    });
  }
}

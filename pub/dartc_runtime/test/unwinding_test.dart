import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('a program can have a range for each of its functions', () {
    // In this order the two kinds have one range each. In the final one they
    // take turns.
    const few = 32800, kinds = [(8, 16), (24, 32)];
    final layout = UnwindLayout(
      unit: 1,
      exits: [for (final kind in kinds) ...List.filled(few, kind)],
    );
    expect(layout.starts.bytes, 4);
    expect(_table(layout, 2 * few, kinds), isNotEmpty);
  });

  test('ranges that the layout does not hold are not cut', () {
    const kinds = [(8, 16), (24, 32)];
    final small = UnwindLayout(unit: 1, exits: kinds);
    expect(small.starts.bytes, 2);
    expect(() => _table(small, 65600, kinds), throwsStateError);
  });
}

List<int> _table(UnwindLayout layout, int functions, List<(int, int)> kinds) {
  final table = UnwindTable('code', layout);
  final (:anchor, :enter) = table.output;
  for (var i = 0; i < functions; i++) {
    enter(i * 16, kinds[i % kinds.length]);
  }
  return table.finish({anchor: 0}, functions * 16);
}

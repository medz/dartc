// Rows of every width around the 512 bytes that a word of marks covers, and
// wider ones. Half of them die, and others move into the space between those
// that stay.
import 'dart:typed_data';

final class Cell(final int row, final int column);

List<Cell> row(int number, int width) => [
  for (var i = 0; i < width; i++) Cell(number, i),
];

Uint8List bytes(int number, int length) =>
    Uint8List(length)..fillRange(0, length, number & 255);

void main() {
  final rows = <List<Cell>>[];
  final data = <Uint8List>[];
  void check(String when) {
    for (final cells in rows) {
      for (final (i, cell) in cells.indexed) {
        if (cell.column != i || cell.row != cells.first.row) throw when;
      }
    }
    for (final values in data) {
      if (values.any((v) => v != values.first)) throw when;
    }
  }

  for (var round = 0; round < 12; round++) {
    for (var width = 56; width <= 72; width += 2) {
      rows.add(row(rows.length, width));
      data.add(bytes(data.length + 1, width * 8 + round));
      if (width % 8 == 0) data.add(bytes(data.length + 1, width * 100));
    }
    for (final list in [rows, data]) {
      for (var i = list.length - 1; i > 0; i -= 2) {
        list.removeAt(i);
      }
    }
    check('round $round');
  }
  print('${rows.length} ${data.length}');
}

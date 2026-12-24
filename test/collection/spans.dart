// Objects of all sizes go into the space that others leave between them: some
// share a narrow span, and some need more than any narrow one has.
import 'dart:typed_data';

final class Node(final int id, final List<int> data) {
  Node? next;

  bool get isWhole => data.every((v) => v == id);
}

var seed = 12345;

int below(int limit) {
  seed = (seed * 1103515245 + 12345) & 0x7fffffff;
  return (seed >> 8) % limit;
}

void main() {
  final kept = List<Node?>.filled(400, null);
  final wide = List<Uint8List?>.filled(8, null);
  void check() {
    for (var node in kept) {
      for (; node != null; node = node.next) {
        if (!node.isWhole) throw 'node ${node.id}';
      }
    }
    for (final bytes in wide) {
      if (bytes != null && bytes.any((v) => v != bytes[0])) throw 'bytes';
    }
  }

  for (var i = 0; i < 24000; i++) {
    // Up to 11 words, sometimes around the width of a line or a wide span.
    final length = switch (below(40)) {
      0 => 110 + below(30),
      1 => below(600),
      _ => below(12),
    };
    final node = Node(i, List.filled(length, i));
    final place = below(kept.length);
    if (below(4) == 0) {
      kept[place] = node;
    } else if (below(8) == 0) {
      kept[place]?.next = node;
    }
    if (i % 400 == 0) {
      final bytes = Uint8List(1 + below(60000));
      if (bytes.any((v) => v != 0)) throw 'not cleared';
      wide[below(wide.length)] = bytes..fillRange(0, bytes.length, i & 255);
    }
    if (i % 3000 == 0) check();
  }
  check();
  print(kept.nonNulls.length);
}

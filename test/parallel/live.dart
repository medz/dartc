// Changes a large graph of objects at random and looks at all of it after each
// round. An object tells its number and holds what follows from that, so one
// that is lost or overwritten shows.
import 'dart:isolate';
import 'dart:typed_data';

final class Node(final int id) {
  Node? first, second;
  List<Node?> many = [];
  final Object data = switch (id % 5) {
    0 => 'text $id',
    1 => Uint8List(id % 300)..fillRange(0, id % 300, id & 255),
    2 => [id, 'x$id', id * 0.5],
    3 => {id: 'v$id'},
    _ => (id, 'r$id'),
  };

  int check() {
    final holds = switch (data) {
      final String text => text == 'text $id',
      final Uint8List bytes =>
        bytes.length == id % 300 && bytes.every((b) => b == id & 255),
      [final int a, final String b, final double c] =>
        a == id && b == 'x$id' && c == id * 0.5,
      final Map<int, String> map => map.length == 1 && map[id] == 'v$id',
      (final int a, final String b) => a == id && b == 'r$id',
      _ => false,
    };
    return holds ? id : throw StateError('$id holds $data');
  }
}

int run(int seed, int size) {
  var state = seed, next = 0, sum = 0;
  int random(int limit) {
    state = state * 6364136223846793005 + 1442695040888963407;
    return (state >>> 33) % limit;
  }

  final nodes = List.generate(size, (_) => Node(next++));
  final ids = List.generate(size, (i) => i);
  final names = Expando<String>(), named = <int>{};
  final seen = <(int, WeakReference<Node>)>[];
  for (var round = 0; round < 6; round++) {
    for (var i = 0; i < size; i++) {
      final at = random(size), node = nodes[at], other = nodes[random(size)];
      switch (random(7)) {
        case 0 || 1:
          ids[at] = next;
          nodes[at] = Node(next++);
        case 2:
          node.first = other;
        case 3:
          node.second = other;
        case 4:
          // The storage that a list leaves goes back at once.
          node.many.add(other);
        case 5:
          names[node] = 'n${node.id}';
          named.add(node.id);
        case _:
          if (i % 16 == 0) seen.add((node.id, WeakReference(node)));
      }
    }
    final wide = List.generate(9000, (i) => i % 3 == 0 ? Node(next++) : null);
    for (final (i, node) in nodes.indexed) {
      if (node.id != ids[i]) throw StateError('$i has ${node.id}');
      for (final n in [node, node.first, node.second, ...node.many]) {
        sum += n?.check() ?? 0;
      }
      final name = named.contains(node.id) ? 'n${node.id}' : null;
      if (names[node] != name) throw StateError('$name is ${names[node]}');
    }
    for (final node in wide) {
      sum += node?.check() ?? 0;
    }
    // What the list still holds cannot be gone.
    final held = ids.toSet();
    for (final (id, reference) in seen) {
      final found = reference.target?.check();
      if (found != id && (found != null || held.contains(id))) {
        throw StateError('$id is $found');
      }
    }
  }
  return sum;
}

void main(List<String> args) async {
  if (args.isEmpty) return print(run(1, 40000));
  print(
    await Future.wait([
      for (var seed = 1; seed < 5; seed++) Isolate.run(() => run(seed, 30000)),
    ]),
  );
}

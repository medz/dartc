// A struct, union or array of C is the words of its object where a part of it is
// read or written at once. Wherever something keeps it, it is one object.
import 'dart:ffi';
import 'dart:isolate';

final class Inner extends Struct {
  @Int32()
  external int first;
  @Int32()
  external int second;
}

final class Node extends Struct {
  @Int32()
  external int key;
  external Inner inner;
  @Array(3)
  external Array<Int32> numbers;
  @Array(2)
  external Array<Inner> many;

  int get twice => key * 2;
  Node get self => this;
}

final class Two extends Struct {
  external Node a;
  external Node b;
}

final class Row extends Struct {
  @Array(4)
  external Array<Int32> cells;

  int operator [](int i) => cells[i];
  void operator []=(int i, int value) => cells[i] = value;
}

final class Table extends Struct {
  external Row row;
}

extension on Node {
  int get thrice => key * 3;
  Node get me => this;
}

class Holder {
  Node? node;
  late Node later;
  final List<Node> list = [];
}

Node same(Node node) => node;
T generic<T>(T value) => value;
Object any(Object value) => value;

void who() {
  final two = Struct.create<Two>()
    ..a.key = 5
    ..b.key = 6;
  final a = two.a;
  print([
    for (final other in [
      a.self,
      a.me,
      same(a),
      generic(a),
      any(a),
      (a, 1).$1,
      [a].single,
    ])
      identical(a, other),
  ]);
  print([a.twice, a.thrice, two.a == two.a, two.a.self.key]);
  final holder = Holder()
    ..node = two.a
    ..later = two.b
    ..list.add(two.a);
  print([holder.node!.key, holder.later.key, holder.list.single.key]);
  final get = () => a, read = () => a.key;
  a.key = 7;
  print([identical(get(), get()), identical(get(), a), read()]);
  final dynamic open = two.a;
  open.key = 8;
  print([two.a.key, open is Struct, any(two.a) is Node, two.a.runtimeType]);
}

void copies() {
  final two = Struct.create<Two>();
  two.a.inner
    ..first = 1
    ..second = 2;
  final given = two.b.inner = two.a.inner;
  two.a.inner.first = 9;
  print([two.b.inner.first, two.b.inner.second, given.first]);
  two.a.many[1].second += 4;
  two.a.many[0].second = two.a.many[1].second;
  two.b = two.a;
  two.a.many[0].second = 0;
  print([two.b.many[0].second, two.b.many[1].second, two.b.inner.first]);
  final numbers = two.a.numbers;
  numbers[2] = 3;
  print([numbers[2], two.a.numbers[2], two.b.numbers[2]]);
  try {
    two.a.numbers[3];
  } on IndexError catch (error) {
    print([error.invalidValue, error.length]);
  }
  final list = [two.a.inner];
  list[0] = two.b.inner;
  print(list[0].first);
}

void variables(bool isB) {
  final two = Struct.create<Two>()
    ..a.key = 1
    ..b.key = 2;
  var node = two.a;
  try {
    if (isB) {
      node = two.b;
      throw 'now';
    }
  } on String {
    node.key = 50;
  } finally {
    node.key++;
  }
  final Node chosen;
  if (isB) {
    chosen = two.b;
  } else {
    chosen = two.a;
  }
  late final lazy = two.b;
  final set = () {
    node = two.a;
  };
  set();
  final Node(:key, inner: Inner(:second)) = two.b;
  print([two.a.key, two.b.key, chosen.key, lazy.key, node.key, key, second]);
}

void checks() {
  final table = Struct.create<Table>();
  table.row[2] = 9;
  table.row[2] += 1;
  print([table.row[2], table.row.cells[2]]);
  final dynamic text = 'no struct';
  try {
    final Node node = text;
    print(node.key);
  } on TypeError {
    print('a type error');
  }
}

Iterable<int> steps(Two two) sync* {
  final a = two.a;
  for (var i = 0; i < 3; i++) {
    a.key += i;
    yield a.key;
  }
}

Future<int> waits(Two two) async {
  final a = two.a, numbers = a.numbers;
  a.key = 5;
  await null;
  numbers[1] = 3;
  return a.key + two.a.numbers[1];
}

/// What holds the memory of a view stays as long as the view.
int collected() {
  final node = Struct.create<Node>();
  final inner = node.inner;
  inner.first = 4;
  var sum = 0;
  for (var i = 0; i < 20000; i++) {
    sum += (Struct.create<Node>()..key = i).key & 1;
  }
  return sum + inner.first;
}

Future<void> main() async {
  who();
  copies();
  variables(false);
  variables(true);
  checks();
  final two = Struct.create<Two>();
  print(steps(two).toList());
  print(await waits(two));
  print(collected());
  two.a.key = 30;
  final copied = await Isolate.run(() => two.a.key + two.a.twice);
  print(copied);
}

import 'dart:async';
import 'dart:typed_data';

/// Lists of lanes where their elements go by any type that they have.
class Node(final int value);

class Box<T>(T value) {
  final items = <T>[value];

  void add(T value) => items.add(value);
  T get last => items.last;
  bool has(Object? other) => other is T;
  List<T> copy() => List.of(items);
}

class Lanes<T extends Int32x4>(final List<T> list) {
  int get sum => list.fold(0, (sum, v) => sum + v.x);
}

extension type Point(Int32x4 lanes) {
  int get x => lanes.x;
}

extension type const Open<T extends Object>(T value) implements Object {}

int points(List<Point> list) => list[1].x + list.last.x;
int ends(List<Lane> list) => list.first.w + list.length;
typedef Lane = Int32x4;

int length(List<Object?> list) => list.length;
Object? first(List<Object?> list) => list[0];
int sumOf(Iterable<Int32x4> lanes) => lanes.fold(0, (sum, v) => sum + v.w);

// Only what these say tells whether a list is one of lanes.
List<Node> nodes(int count) {
  final list = <Node>[];
  for (var i = 0; i < count; i++) {
    list.add(Node(i));
  }
  return list;
}

List<Int32x4> lanes(int count) {
  final list = Int32x4List(count);
  for (var i = 0; i < count; i++) {
    list[i] = Int32x4(i, 1, 2, 3);
  }
  return list;
}

List<Int32x4?> someLanes(int count) {
  if (count > 5) return [null];
  return lanes(count);
}

List<Node?> someNodes(int count) => [Node(1), null, if (count > 9) Node(2)];

void both(bool flag) {
  final list = flag ? nodes(3) : lanes(4);
  print((list.length, list[1] is Node, list.last is Int32x4));
  final other = flag ? lanes(4) : nodes(3);
  print((other.length, other[1] is Node, other.last is Int32x4));
  final some = flag ? someNodes(2) : someLanes(4);
  print((some.length, some[1] is Node, some.last is Int32x4));
}

T pick<T>(List<T> list, int i) => list[i];

void store(List<Object?> list, Object? value) {
  try {
    list[0] = value;
    print('stored');
  } on TypeError {
    print('refused');
  }
}

Future<void> main() async {
  final ints = Int32x4List(3), singles = Float32x4List(2);
  final doubles = Float64x2List(2);
  for (var i = 0; i < 3; i++) {
    ints[i] = Int32x4(i, i + 1, i + 2, i + 3);
  }
  singles[1] = Float32x4(1, 2, 3, 4);
  doubles[1] = Float64x2(5, 6);

  // The elements by types that others have too.
  final List<Object?> any = ints;
  final List<Object> objects = singles;
  final List<Int32x4?> optional = ints;
  final List<FutureOr<Int32x4>> either = ints;
  print((length(any), length(objects), optional.length, either.length));
  print((first(any), objects[1], optional[2]?.z, await either[1]));
  final List<List<Object?>> all = [
    ints,
    singles,
    doubles,
    [Node(1)],
    [1, 2],
    ['a'],
    <Int32x4>[ints[0]],
  ];
  for (final list in all) {
    print((
      list.length,
      list is List<Int32x4>,
      list is List<Object>,
      list is List<Node>,
      list is List<Int32x4?>,
      list is TypedData,
    ));
  }

  // Lists that grow, sets, maps and what is made of them.
  final List<Int32x4> grown = [...ints, ints[1] + ints[2]];
  grown.sort((a, b) => b.x - a.x);
  print((grown.length, sumOf(grown), sumOf(ints), grown.first.x));
  print(ints.map((v) => v.y).toList());
  print(ints.where((v) => v.x > 0).map((v) => v.x).toList());
  print(<Float64x2>{doubles[0], doubles[1]}.length);
  final named = <String, Float32x4>{'a': singles[1]};
  print(named['a']!.w);
  print(named['b']?.w);
  print(ints.cast<Object>().length);
  print(ints.reversed.first.x);
  print(Lanes(ints).sum + Lanes(grown).sum);

  print(points(ints as List<Point>) + points(grown as List<Point>));
  print(ends(ints) + ends(grown));
  final List<Open<Int32x4>> opened = ints as List<Open<Int32x4>>;
  print(opened[2].value.y);
  List<Int32x4> make() => ints;
  final Iterable<Int32x4> Function() later = make;
  print(later().elementAt(2).x);

  both(true);
  both(false);

  // Classes with a type parameter.
  final box = Box(ints[2])..add(ints[0]);
  final Box<Object> wide = box;
  print((box.last.w, wide.has(ints[1]), wide.has(1), box.copy().length));
  final nodes = Box(Node(4))..add(Node(5));
  print((nodes.last.value, nodes.has(ints[0]), nodes.copy()[0].value));
  print((pick(ints, 1).x, pick(nodes.items, 1).value, pick([1.5], 0)));
  try {
    wide.add('no lanes');
  } on TypeError {
    print('not added');
  }

  // Records of lanes.
  final pairs = [(ints[1], 1), (ints[2], 2)];
  final List<(Object, int)> open = pairs;
  final List<Object?> records = pairs;
  print((pairs.last.$1.x, open.first.$2, records.length, pairs is List<Node>));
  final List<(Int32x4?, int)> some = [...pairs, (null, 3)];
  print((some[2].$1?.x, some[1].$1?.y, Box(pairs.first).last.$1.w));
  store(open, (Node(1), 1));
  store(open, pairs[1]);
  print(pairs[0].$1.x);

  // Stores that the elements do not allow.
  store(any, Node(1));
  store(any, ints[2]);
  store(grown, 1);
  print(ints[0].x);

  // What is dynamic.
  final dynamic list = ints;
  list[1] = list[2];
  print(list[1].x + list.length);
  try {
    list[1] = 3;
  } on TypeError {
    print('refused');
  }
  await for (final v in Stream.fromIterable(doubles)) {
    print(v.y);
  }
  final (Int32x4 pair, List<Int32x4> rest) = (ints[1], grown);
  print(switch (rest) {
    [final a, ..., final b] => a.x + b.x + pair.x,
    _ => 0,
  });
}

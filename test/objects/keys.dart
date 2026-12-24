// Hash collections find a key by its [==](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/object.dart)
// and hashCode, which agree, and identity collections by the object itself.
import 'dart:collection';

/// Equal to another point with the same place. Many of them share a hash.
final class Point(final int x, final int y) {
  static int compared = 0;

  @override
  bool operator ==(Object other) {
    compared++;
    return other is Point && other.x == x && other.y == y;
  }

  @override
  int get hashCode => x % 7;

  @override
  String toString() => '$x.$y';
}

void found(Map<Point, int> map, bool linked) {
  final first = Point(1, 2);
  map
    ..[first] = 1
    ..[Point(8, 2)] = 2
    ..[Point(1, 3)] = 3
    ..[Point(1, 2)] = 4;
  print('${map.length} ${map[Point(1, 2)]} ${map[Point(8, 2)]}');
  print('${map[Point(15, 2)]} ${map.containsKey(Point(2, 1))}');
  // A replaced value [keeps the key](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/collection/linked_hash_map.dart#L18-L24)
  // that was there and its place.
  if (linked) {
    print('${map.keys.toList()} ${identical(map.keys.first, first)}');
  }
  print('${map.remove(Point(8, 2))} ${map.remove(Point(8, 2))}');
  print('${map.length} ${map[Point(1, 3)]}');
}

void identities(Map<Point, int> map, Set<Object> set) {
  final a = Point(1, 2), b = Point(1, 2);
  Point.compared = 0;
  map
    ..[a] = 1
    ..[b] = 2
    ..[a] = 3;
  print('${map.length} ${map[a]} ${map[b]} ${map[Point(1, 2)]}');
  print('${set.add(a)} ${set.add(b)} ${set.add(a)} ${set.contains(b)}');
  print('${set.remove(a)} ${set.contains(a)} ${set.length}');
  print(Point.compared);
}

/// Each key leaves again while others arrive, so a table grows and reuses
/// what it gave up.
void grown(Map<Point, int> map, bool linked, int count) {
  for (var i = 0; i < count; i++) {
    map[Point(i, i & 3)] = i;
    if (i.isOdd) map.remove(Point(i ~/ 2, i ~/ 2 & 3));
  }
  var sum = 0, last = -1, ordered = true;
  map.forEach((key, value) {
    sum += value;
    if (value < last) ordered = false;
    last = value;
  });
  print('${map.length} $sum ${!linked || ordered}');
}

void main() {
  found(HashMap(), false);
  grown(HashMap(), false, 400);
  found({}, true);
  grown({}, true, 400);
  identities(HashMap.identity(), HashSet.identity());
  identities(LinkedHashMap.identity(), LinkedHashSet.identity());
}

// Nanoseconds for each key: the best of several rounds. dart run or compile; prints "name ns".
import 'dart:collection';

var seed = 12345;
int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;

final class Thing(final int number);

/// Equal by what it has, as many classes of programs are.
final class Point(final int x, final int y) {
  @override
  bool operator ==(Object other) => other is Point && other.x == x && other.y == y;
  @override
  int get hashCode => x << 8 ^ y;
}

var sink = 0;

void measure(String name, int keys, void Function() run) {
  // Enough rounds for about two million keys in each of the samples.
  final rounds = (300000 ~/ keys).clamp(1, 100000);
  var best = double.infinity;
  for (var sample = 0; sample < 7; sample++) {
    final watch = Stopwatch()..start();
    for (var i = 0; i < rounds; i++) {
      run();
    }
    final each = watch.elapsedMicroseconds * 1000 / (rounds * keys);
    if (each < best) best = each;
  }
  print('$name ${best.toStringAsFixed(2)}');
}

void maps<K extends Object>(String kind, List<K> keys, List<K> others, Map<K, int> Function() make) {
  final n = keys.length, name = '$kind $n';
  final full = make();
  for (final (i, k) in keys.indexed) full[k] = i;
  measure('$name map insert', n, () {
    final map = make();
    for (var i = 0; i < n; i++) map[keys[i]] = i;
    sink += map.length;
  });
  measure('$name map hit', n, () {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += full[keys[i]]!;
    sink += sum;
  });
  measure('$name map miss', n, () {
    var sum = 0;
    for (var i = 0; i < n; i++) if (full[others[i]] == null) sum++;
    sink += sum;
  });
  measure('$name map update', n, () {
    for (var i = 0; i < n; i++) full[keys[i]] = i;
  });
  measure('$name map putIfAbsent', n, () {
    final map = make();
    for (var i = 0; i < n; i++) map.putIfAbsent(keys[i], () => i);
    sink += map.length;
  });
  measure('$name map keys', n, () {
    for (final k in full.keys) if (identical(k, others[0])) sink++;
  });
  measure('$name map entries', n, () {
    var sum = 0;
    for (final MapEntry(:value) in full.entries) sum += value;
    sink += sum;
  });
  measure('$name map forEach', n, () {
    var sum = 0;
    full.forEach((_, v) => sum += v);
    sink += sum;
  });
  measure('$name map remove', n, () {
    for (var i = 0; i < n; i++) full.remove(keys[i]);
    for (var i = 0; i < n; i++) full[keys[i]] = i;
  });
  measure('$name map copy', n, () => sink += Map.of(full).length);
}

void sets<K extends Object>(String kind, List<K> keys, List<K> others, Set<K> Function() make) {
  final n = keys.length, name = '$kind $n';
  final full = make()..addAll(keys);
  measure('$name set add', n, () {
    final set = make();
    for (var i = 0; i < n; i++) set.add(keys[i]);
    sink += set.length;
  });
  measure('$name set hit', n, () {
    for (var i = 0; i < n; i++) if (full.contains(keys[i])) sink++;
  });
  measure('$name set miss', n, () {
    for (var i = 0; i < n; i++) if (full.contains(others[i])) sink++;
  });
  measure('$name set iterate', n, () {
    for (final k in full) if (identical(k, others[0])) sink++;
  });
  measure('$name set toSet', n, () => sink += full.toSet().length);
  measure('$name set from list', n, () => sink += {...keys}.length);
}

void all<K extends Object>(String kind, int n, K Function(int) key, {bool identity = false}) {
  final keys = [for (var i = 0; i < n; i++) key(2 * i)];
  final others = [for (var i = 0; i < n; i++) key(2 * i + 1)];
  maps<K>(kind, keys, others, identity ? Map.identity : () => {});
  sets<K>(kind, keys, others, identity ? Set.identity : () => {});
}


void walk<K extends Object>(String kind, int n, K Function(int) key) {
  final keys = [for (var i = 0; i < n; i++) key(i)];
  final map = {for (final (i, k) in keys.indexed) k: i}, set = {...keys};
  final first = keys[0];
  measure('$kind $n count keys', n, () { var c = 0; for (final _ in map.keys) c++; sink += c; });
  measure('$kind $n count set', n, () { var c = 0; for (final _ in set) c++; sink += c; });
  measure('$kind $n count list', n, () { var c = 0; for (final _ in keys) c++; sink += c; });
  measure('$kind $n identical set', n, () { for (final k in set) if (identical(k, first)) sink++; });
  measure('$kind $n identical list', n, () { for (final k in keys) if (identical(k, first)) sink++; });
  measure('$kind $n set toList', n, () => sink += set.toList().length);
  measure('$kind $n keys toList', n, () => sink += map.keys.toList().length);
  measure('$kind $n set forEach', n, () => set.forEach((k) { if (identical(k, first)) sink++; }));
  measure('$kind $n set any', n, () { if (set.any((k) => identical(k, 5))) sink++; });
}
void main() {
  for (final n in [4, 100, 5000]) {
    walk<int>('int', n, (i) => i);
    walk<String>('text', n, (i) => 'name$i');
    walk<Thing>('object', n, Thing.new);
    walk<Point>('point', n, (i) => Point(i, 1));
  }
  for (final n in [100, 5000]) {
    final things = {for (var i = 0; i < n; i++) Thing(i)};
    measure('things $n sum of a set', n, () { var s = 0; for (final t in things) s += t.number; sink += s; });
    final map = {for (final t in things) t: t.number};
    measure('things $n sum of keys', n, () { var s = 0; for (final t in map.keys) s += t.number; sink += s; });
    measure('things $n sum of values', n, () { var s = 0; for (final v in map.values) s += v; sink += s; });
    measure('things $n sum of entries', n, () { var s = 0; for (final e in map.entries) s += e.key.number + e.value; sink += s; });
  }
  if (sink == 42) print(sink);
}

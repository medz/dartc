// A young collection looks only through the parts of a large old array into
// which something was stored. Each element names an object with its own number.

import 'dart:typed_data';

final class Item(final int number, final List<int> digits);

Item make(int n) => Item(n, [n, n ^ 0x55, n >> 3]);

int garbage(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += [i, i + 1, i + 2].length;
  }
  return sum;
}

/// What a view holds looks like a reference, but leads into the bytes.
final _bytes = Uint8List(1 << 12)..fillRange(0, 1 << 12, 0xff);

List<Uint8List> views(int n) => [
  for (var i = 0; i < n; i++) Uint8List.sublistView(_bytes, i * 8 % 4000),
];

void check(List<Item?> items, List<int> wanted, String what) {
  for (var i = 0; i < wanted.length; i++) {
    final item = items[i], n = wanted[i];
    if (item == null
        ? n >= 0
        : item.number != n || item.digits[1] != n ^ 0x55) {
      throw StateError('$what: element $i');
    }
  }
}

/// Stores at the ends of the array and of its parts, and at random.
int stores(int length) {
  final items = List<Item?>.filled(length, null);
  final beside = views(200);
  final wanted = List.filled(length, -1);
  garbage(400000);
  var seed = length, next = 0;
  void put(int at) {
    if (at < 0 || at >= length) return;
    items[at] = make(next);
    wanted[at] = next++;
  }

  for (var round = 0; round < 24; round++) {
    for (final part in [0, 1, 2, 3, length ~/ 128 - 1, length ~/ 128]) {
      put(part * 128 - 1);
      put(part * 128);
      put(part * 128 + round);
    }
    put(length - 1 - round);
    for (var i = 0; i < 40; i++) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      put((seed >> 8) % length);
      if (i % 8 == 0) garbage(3000);
    }
    garbage(30000);
    // An element can go to another part, and lose its place in this one.
    final from = (seed >> 4) % length, to = (seed >> 12) % length;
    final item = items[from], number = wanted[from];
    items[from] = items[to];
    wanted[from] = wanted[to];
    garbage(30000);
    items[to] = item;
    wanted[to] = number;
    garbage(30000);
    check(items, wanted, 'a list of $length');
  }
  return next + beside.length;
}

/// A list that grows gives its old storage back while parts of it wait for the
/// collector, and other objects take the place.
int growing() {
  final lists = [for (var i = 0; i < 4; i++) <Item?>[]];
  final wanted = [for (var i = 0; i < 4; i++) <int>[]];
  final others = <List<Uint8List>>[];
  var next = 0;
  for (var round = 0; round < 60; round++) {
    for (var k = 0; k < lists.length; k++) {
      for (var i = 0; i < 137 * (k + 1); i++) {
        lists[k].add(make(next));
        wanted[k].add(next++);
        final at = i * 7919 % lists[k].length;
        lists[k][at] = make(next);
        wanted[k][at] = next++;
      }
      others.add(views(300));
      garbage(2000 * (round % 5));
    }
  }
  for (var k = 0; k < lists.length; k++) {
    check(lists[k], wanted[k], 'a growing list');
  }
  return next + others.length;
}

/// Every part of the storage waits when the list leaves it for a larger one.
int leaving() {
  final others = <List<Uint8List>>[];
  var sum = 0;
  for (var round = 0; round < 12; round++) {
    final items = <Item?>[];
    for (var i = 0; i < 9000 + 700 * round; i++) {
      items.add(null);
    }
    garbage(200000);
    for (var i = 0; i < items.length; i += 64) {
      items[i] = make(i);
    }
    final length = items.length;
    while (items.length < 2 * length) {
      items.add(null);
    }
    for (var i = 0; i < 40; i++) {
      others.add(views(3000));
      if (others.length > 6) others.removeAt(0);
    }
    for (var i = 0; i < length; i += 64) {
      sum += items[i]!.number + items[i]!.digits.length;
    }
  }
  return sum + others.length;
}

int maps() {
  final map = <String, Item>{};
  for (var i = 0; i < 60000; i++) {
    final k = i * 7919 % 20011;
    map['$k'] = make(k);
    if (i % 977 == 0) garbage(9000);
    if (i % 13 == 0) map.remove('${i * 31 % 20011}');
  }
  map.forEach((key, item) {
    if (key != '${item.number}' || item.digits[0] != item.number) {
      throw StateError('a map: $key');
    }
  });
  return map.length;
}

void main() {
  for (final length in [511, 512, 513, 639, 640, 641, 1000, 4096, 70001]) {
    print('$length: ${stores(length)}');
  }
  print(growing());
  print(leaving());
  print(maps());
}

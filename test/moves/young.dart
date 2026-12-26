// Objects that live on through several collections while others die around
// them, and what depends on where each of them is.
import 'dart:typed_data';

final class Node(final int number, final Node? next) {
  // A field of each kind, and one that a collection has to follow.
  double half = 0;
  late final List<Node?> others = List.filled(number % 5, null);
}

final class Key(final int number);

/// Makes garbage of all sizes, more than the chunks hold.
int waste(int rounds) {
  var sum = 0;
  for (var i = 0; i < rounds; i++) {
    final list = List<Object?>.filled(i % 40, null);
    if (i % 40 > 0) list[0] = Key(i);
    sum += list.length + 'text $i'.length;
  }
  return sum;
}

/// An old list that names new objects, long enough to be looked at in parts.
void storesInOld() {
  final old = List<Node?>.filled(3000, null);
  waste(200000);
  for (var round = 0; round < 6; round++) {
    for (var i = round; i < old.length; i += 7) {
      old[i] = Node(i, old[(i * 31) % old.length])..half = i / 2;
    }
    waste(60000);
  }
  var count = 0;
  for (final (i, node) in old.indexed) {
    if (node == null) continue;
    if (node.number != i || node.half != i / 2) throw StateError('$i');
    if (node.others.length != i % 5) throw StateError('others of $i');
    count++;
  }
  print('old list: $count');
}

/// Hashes stay the same, of objects that move before and after they are asked.
void hashes() {
  final keys = [for (var i = 0; i < 5000; i++) Key(i)];
  final early = [for (final k in keys.take(2500)) identityHashCode(k)];
  final places = Map<Key, int>.identity();
  for (final k in keys) {
    if (k.number.isEven) places[k] = k.number;
  }
  final notes = Expando<int>();
  for (final k in keys) {
    if (k.number % 3 == 0) notes[k] = k.number;
  }
  final late = [for (final k in keys) identityHashCode(k)];
  for (var round = 0; round < 4; round++) {
    waste(60000);
    for (final k in keys) {
      final n = k.number;
      if (n < early.length && early[n] != identityHashCode(k)) {
        throw StateError('early hash of $n');
      }
      if (late[n] != identityHashCode(k)) throw StateError('hash of $n');
      if (places[k] != (n.isEven ? n : null)) throw StateError('place of $n');
      if (notes[k] != (n % 3 == 0 ? n : null)) throw StateError('note of $n');
    }
  }
  print('hashes: ${late.toSet().length > 4990}');
}

/// A weak reference follows an object, and lets go of one that died.
void weak() {
  final kept = [for (var i = 0; i < 2000; i++) Key(i)];
  final all = [for (final k in kept) WeakReference(k)];
  final lost = [for (var i = 0; i < 2000; i++) WeakReference(Key(-i))];
  waste(400000);
  for (final (i, w) in all.indexed) {
    if (!identical(w.target, kept[i])) throw StateError('weak $i');
  }
  print('weak: ${lost.where((w) => w.target == null).length > 1900}');
}

/// Views name bytes inside of other objects, which stay where they are.
void views() {
  final views = <Uint8List>[];
  for (var i = 0; i < 2000; i++) {
    final data = Uint32List(8 + i % 90)..fillRange(0, 8 + i % 90, i);
    views.add(Uint8List.sublistView(data, 4));
    if (i % 100 == 0) waste(5000);
  }
  waste(200000);
  for (final (i, v) in views.indexed) {
    final data = ByteData.sublistView(v);
    for (var at = 0; at < v.length; at += 4) {
      if (data.getUint32(at, Endian.host) != i) throw StateError('view $i');
    }
  }
  print('views: ${views.length}');
}

/// Large objects are not copied, and long chains need no stack.
void shapes() {
  Node? chain;
  final large = <List<int>>[];
  for (var i = 0; i < 200000; i++) {
    chain = Node(i, i % 1000 == 0 ? null : chain);
    if (i % 2000 == 0) large.add(List.filled(1500, i));
  }
  var length = 0;
  for (var n = chain; n != null; n = n.next) {
    length++;
  }
  for (final (i, list) in large.indexed) {
    if (list.any((n) => n != i * 2000)) throw StateError('large $i');
  }
  print('chain: $length');
}

/// A cache whose entries give way at random, so that there are small gaps among
/// old objects everywhere, with much garbage for each entry or with none. New
/// arrays hold nothing, wherever they are.
void cache(int entries, int garbage) {
  final all = List<List<Object?>?>.filled(entries, null);
  var random = 88172645463325252, sum = 0;
  for (var i = 0; i < entries * 12; i++) {
    random ^= random << 13;
    random ^= random >>> 7;
    random ^= random << 17;
    final at = (random >>> 1) % entries;
    final old = all[at];
    if (old != null && (old.last as Key).number % entries != at) {
      throw StateError('entry $at');
    }
    for (var k = 0; k < garbage; k++) {
      sum += List.filled(k + 4, k).length;
    }
    final entry = List<Object?>.filled(2 + (random >>> 40) % 30, null);
    if (entry.any((e) => e != null)) throw StateError('new entry $at');
    entry.last = Key(i * entries + at);
    all[at] = entry;
  }
  print('cache: ${all.nonNulls.length > entries * 0.99} $sum');
}

final class Link(final Key key) {
  Link? next;
}

/// Old links that are dead name new ones, which moves those for nothing until
/// all is traced. A large array may then get their place, and holds nothing.
void queue(int links, int garbage) {
  var first = Link(Key(0)), last = first, count = 1;
  for (var i = 1; i < links; i++) {
    last = last.next = Link(Key(i));
    count++;
    // It gets longer all the time, so the heap has to grow.
    if (count > i ~/ 8) {
      first = first.next!;
      count--;
    }
    if (i % garbage == 0) {
      final large = List<Object?>.filled(600 + i % 7000, null);
      if (large.any((e) => e != null)) throw StateError('large array of $i');
    }
  }
  for (Link? link = first; link != null; link = link.next) {
    count--;
  }
  print('queue: $count ${last.key.number}');
}

final class Holder() {
  Object? held;
}

/// A dead old holder keeps new objects for one more collection, which moves
/// them. The array that asked for the collection may get the place of what moved,
/// and holds nothing.
void holders(int seed) {
  var state = seed * 0x9e3779b97f4a7c15 | 1;
  int below(int limit) {
    state ^= state << 13;
    state ^= state >>> 7;
    state ^= state << 17;
    return (state >>> 1) % limit;
  }

  final keep = <Object>[];
  final all = List.generate(10 + below(200), (_) => Holder());
  final links = 5 + below(12000), steps = 1 + below(3);
  final wide = 1100 + below(60000), live = below(6);
  for (var round = 0; round < 60; round++) {
    for (var i = 0; i < steps; i++) {
      final at = below(all.length);
      Node? last;
      for (var j = 0; j < links; j++) {
        last = Node(j, last);
      }
      all[at].held = last;
      if (i == 0) all[at] = Holder();
    }
    for (var i = 0; i < live; i++) {
      keep.add(List.filled(900, i));
    }
    final length = 1100 + below(wide);
    final list = List<Object?>.filled(length, null);
    final bytes = Uint8List(length * 8);
    if (list.any((e) => e != null) || bytes.any((e) => e != 0)) {
      throw StateError('array of $length');
    }
  }
  print('holders: ${keep.length}');
}

void main() {
  storesInOld();
  hashes();
  weak();
  views();
  shapes();
  queue(400000, 20);
  cache(20000, 0);
  cache(20000, 8);
  cache(200000, 4);
  holders(49);
  holders(112);
}

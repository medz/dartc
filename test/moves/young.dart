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

void main() {
  storesInOld();
  hashes();
  weak();
  views();
  shapes();
}

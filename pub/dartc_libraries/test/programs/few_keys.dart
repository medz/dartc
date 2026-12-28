/// Hash tables with so few keys that they find them without cells, and what
/// happens as they get more and fewer again.
library;

import 'dart:collection';
import 'dart:math';

void main() {
  for (var seed = 0; seed < 40; seed++) {
    _againstModel(seed, (i) => i);
    _againstModel(seed, (i) => 'key $i');
    _againstModel(seed, (i) => i.isEven ? i : i + 0.5);
    _againstModel(seed, (i) => (i, '$i'));
    // All with one hash, two and as many as there are keys.
    for (final hashes in [1, 2, 7]) {
      _againstModel(seed, (i) => _Key(i, i % hashes));
    }
    _againstModel(
      seed,
      _Same.new,
      map: LinkedHashMap.identity,
      set: LinkedHashSet.identity,
    );
    _againstModel(seed, (i) => i, map: _byRemainder, set: _setByRemainder);
  }
  _numbers();
  _changes();
  _keysThatChange();
}

Map<Object, int> _byRemainder() => LinkedHashMap(
  equals: (a, b) => a as int == b as int,
  hashCode: (key) => (key as int) % 3,
  isValidKey: (key) => key is int && key < 100,
);

Set<Object> _setByRemainder() => LinkedHashSet(
  equals: (a, b) => a as int == b as int,
  hashCode: (key) => (key as int) % 3,
);

final class _Key(final int id, final int _hash) {
  @override
  int get hashCode => _hash;
  @override
  bool operator ==(Object other) => other is _Key && other.id == id;
}

final class _Same(final int id) {
  @override
  int get hashCode => 0;
  @override
  bool operator ==(Object other) => true;
}

/// Does the same operations on a map, on a set and on two plain lists, so that
/// the number of keys goes up and down between none and eight.
void _againstModel(
  int seed,
  Object Function(int i) key, {
  Map<Object, int> Function() map = LinkedHashMap.new,
  Set<Object> Function() set = LinkedHashSet.new,
}) {
  final random = Random(seed);
  final all = [for (var i = 0; i < 8; i++) key(i)];
  var own = map(), elements = set();
  final keys = <int>[], values = <int>[];
  final most = 3 + seed % 6;
  for (var step = 0; step < 120; step++) {
    final i = random.nextInt(all.length), at = keys.indexOf(i);
    switch (random.nextInt(12)) {
      case < 6 when at >= 0 || keys.length < most:
        own[all[i]] = step;
        elements.add(all[i]);
        if (at < 0) {
          keys.add(i);
          values.add(step);
        } else {
          values[at] = step;
        }
      case < 9:
        assert(own.remove(all[i]) == (at < 0 ? null : values.removeAt(at)));
        elements.remove(all[i]);
        if (at >= 0) keys.removeAt(at);
      case 9:
        // A copy has places of its own.
        final before = own;
        own = map()..addAll(before);
        elements = elements.toSet();
        before.clear();
      case 10 when random.nextInt(4) == 0:
        own.removeWhere((key, value) => value.isEven);
        elements.retainWhere(own.containsKey);
        for (var at = keys.length - 1; at >= 0; at--) {
          if (values[at].isEven) {
            keys.removeAt(at);
            values.removeAt(at);
          }
        }
      case 11 when random.nextInt(8) == 0:
        own.clear();
        elements.clear();
        keys.clear();
        values.clear();
    }
    assert(own.length == keys.length && elements.length == keys.length);
    // The keys stay in the order in which they came.
    final [first, second] = [own.keys.iterator, elements.iterator];
    for (final i in keys) {
      assert(first.moveNext() && identical(first.current, all[i]));
      assert(second.moveNext() && identical(second.current, all[i]));
    }
    assert(!first.moveNext() && !second.moveNext());
    for (var i = 0; i < all.length; i++) {
      final at = keys.indexOf(i);
      assert(own[all[i]] == (at < 0 ? null : values[at]));
      assert(elements.contains(all[i]) == at >= 0);
    }
  }
}

/// A key can equal one of another type.
void _numbers() {
  final Map<Object?, String> map = {1: 'a', 2.0: 'b', null: 'c'};
  assert(map[1.0] == 'a' && map[2] == 'b' && map[null] == 'c');
  assert(map['1'] == null && map.remove(1.0) == 'a' && map.length == 2);
  map[double.nan] = 'd';
  assert(map[double.nan] == null && map.length == 3);
}

/// A table may not change below who walks through it, in neither form nor
/// from one to the other.
void _changes() {
  for (var count = 1; count < 7; count++) {
    final keys = [for (var i = 0; i < count; i++) i];
    for (final change in <void Function(Map<int, int>)>[
      (map) => map[100] = 0,
      (map) => map.remove(0),
      (map) => map.clear(),
    ]) {
      final map = {for (final key in keys) key: key};
      assert(_throwsConcurrent(() => map.forEach((_, _) => change(map))));
      final other = {for (final key in keys) key: key};
      assert(
        _throwsConcurrent(() {
          for (final _ in other.keys) {
            change(other);
          }
        }),
      );
    }
    // To write to a key that is there changes no place.
    final map = {for (final key in keys) key: key};
    for (final key in map.keys) {
      map[key] = 7;
    }
    assert(map.values.every((value) => value == 7));
  }
}

/// Comparing keys can run code that changes the table.
void _keysThatChange() {
  for (var count = 1; count < 7; count++) {
    final map = <Object, int>{};
    for (var i = 0; i < count; i++) {
      map[_Meddler(map)] = i;
    }
    assert(map.length == count);
    _Meddler.meddles = true;
    assert(_throwsConcurrent(() => map[_Meddler(map)]));
    _Meddler.meddles = false;
  }
}

final class _Meddler(final Map<Object, int> _map) {
  static bool meddles = false;

  @override
  int get hashCode => 1;
  @override
  bool operator ==(Object other) {
    if (meddles) _map.clear();
    return false;
  }
}

bool _throwsConcurrent(void Function() action) {
  try {
    action();
  } on ConcurrentModificationError {
    return true;
  }
  return false;
}

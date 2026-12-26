// ignore_for_file: collection_methods_unrelated_type

import 'dart:collection';
import 'dart:math';

void main() {
  _againstModel(<int, int>{}, isSorted: false);
  _againstModel(HashMap<int, int>(), isSorted: false);
  _againstModel(SplayTreeMap<int, int>(), isSorted: true);
  _order();
  _creation();
  _copies();
  _keys();
  _updates();
  _concurrent();
  _constants();
  _trees();
  _ofUsers();
  _sets();
  _newest();
}

/// Does the same operations on [map] and on two plain lists.
void _againstModel(Map<int, int> map, {required bool isSorted}) {
  final random = Random(11);
  final keys = <int>[];
  final values = <int>[];
  for (var step = 0; step < 6000; step++) {
    // First the map grows, and then it shrinks.
    final isAdding = random.nextInt(8) < (step < 3000 ? 6 : 2);
    final key = random.nextInt(400) * 0x100000001 - 200;
    final at = keys.indexOf(key);
    if (isAdding) {
      map[key] = step;
      if (at < 0) {
        final place = isSorted
            ? keys.where((own) => own < key).length
            : keys.length;
        keys.insert(place, key);
        values.insert(place, step);
      } else {
        values[at] = step;
      }
    } else {
      assert(map.remove(key) == (at < 0 ? null : values.removeAt(at)));
      if (at >= 0) keys.removeAt(at);
    }
    assert(map.length == keys.length && map.containsKey(key) == isAdding);
    if (step % 97 == 0) {
      assert(_isList(map.keys, keys) && _isList(map.values, values));
    }
  }
  map.removeWhere((key, value) => key.isEven);
  assert(map.keys.every((key) => key.isOdd));
  assert(map.length == keys.where((key) => key.isOdd).length);
  assert(keys.every((key) => map.containsKey(key) == key.isOdd));
  map.clear();
  assert(map.isEmpty && map.keys.isEmpty && map[keys.first] == null);
}

void _order() {
  final map = <String, int>{'c': 1, 'a': 2, 'b': 3};
  map['a'] = 4;
  map.remove('c');
  map['c'] = 5;
  assert('$map' == '{a: 4, b: 3, c: 5}');
  assert(
    _isList(map.entries.map((e) => '${e.key}${e.value}'), ['a4', 'b3', 'c5']),
  );
  final own = <String, Object?>{};
  own['own'] = own;
  assert('$own' == '{own: {...}}');
}

void _creation() {
  assert(Map<int, int>.from(<num, num>{1: 2})[1] == 2);
  assert(_throws<TypeError>(() => Map<int, int>.from(<num, num>{1.5: 2})));
  assert('${Map.fromIterables([1, 2, 1], ['a', 'b', 'c'])}' == '{1: c, 2: b}');
  assert(_throws<ArgumentError>(() => Map.fromIterables([1], <int>[])));
  assert(_throws<ArgumentError>(() => Map.fromIterables(<int>[], [1])));
  final squares = Map<int, int>.fromIterable([
    1,
    2,
    3,
  ], value: (x) => (x as int) * x);
  assert('$squares' == '{1: 1, 2: 4, 3: 9}');
  assert('${Map.fromEntries([const MapEntry(1, 2)])}' == '{1: 2}');
  final texts = squares.map((k, v) => MapEntry('$k', v));
  assert(texts['3'] == 9);
}

/// Copies are independent of what they were made from.
void _copies() {
  for (final length in [1, 4, 5, 9, 100, 1000]) {
    final map = {for (var key = 0; key < length; key++) key * 7: '$key'};
    final Map<num, Object?> wide = Map<num, Object?>.of(map);
    wide[1.5] = null;
    wide[7] = 'seven';
    assert(wide.length == (length == 1 ? 3 : length + 1) && wide[0.0] == '0');
    assert(map.length == length && !map.containsKey(1.5));
    assert(length == 1 || map[7] == '1');

    // Tables with room left by removed keys, also as the target.
    for (var key = 1; key < length; key += 2) {
      assert(map.remove(key * 7) == '$key');
    }
    final fewer = Map.of(map)..[7] = 'new';
    assert(fewer.length == map.length + 1 && fewer.keys.last == 7);
    assert(_isList(fewer.keys.take(map.length), map.keys));
    fewer
      ..clear()
      ..addAll(map);
    assert(_isList(fewer.values, map.values) && fewer[7] == null);

    final set = {for (var key = 0; key < length; key++) 'key $key'};
    final other = set.toSet()..remove('key 0');
    assert(set.length == length && set.contains('key 0'));
    assert(other.length == length - 1 && other.add('key 0'));
    assert(other.last == 'key 0' && other.containsAll(set));
    final objects = Set<Object>.of(set)..add(length);
    assert(objects.contains(length) && objects.length == length + 1);
  }
  final constant = Map.of(const {'a': 1, 'b': 2})..['c'] = 3;
  assert(constant.remove('a') == 1 && constant.length == 2);
  final itself = <int>{};
  itself.addAll(itself);
  assert(itself.isEmpty && itself.add(1));
  itself.addAll(itself);
  assert(itself.single == 1);

  // Keys that are equal here differ in the source.
  final identity = Set<List<int>>.identity()
    ..addAll([
      [1],
      [1],
    ]);
  final equal = LinkedHashSet<List<int>>(
    equals: (a, b) => a.first == b.first,
    hashCode: (key) => key.first,
  )..addAll(identity);
  assert(identity.length == 2 && equal.length == 1);

  final growing = <int, int>{};
  final keys = growing.keys.iterator;
  growing.addAll({1: 1});
  var isRefused = false;
  try {
    keys.moveNext();
  } on ConcurrentModificationError {
    isRefused = true;
  }
  assert(isRefused);
}

void _keys() {
  // A key of another type finds an equal one.
  final ints = <int, String>{1: 'one'};
  assert(ints[1.0] == 'one' && ints['1'] == null && ints.remove(1.0) == 'one');
  final nullable = <int?, int?>{null: 1, 2: null};
  assert(nullable[null] == 1 && nullable.containsKey(2) && nullable[2] == null);
  final doubles = <double, int>{0.0: 1, double.nan: 2};
  assert(doubles[-0.0] == 1 && !doubles.containsKey(double.nan));

  final folded = HashMap<String, int>(
    equals: (a, b) => a.toLowerCase() == b.toLowerCase(),
    hashCode: (key) => key.toLowerCase().hashCode,
    isValidKey: (key) => key is String && key != '',
  );
  folded['Key'] = 1;
  folded['KEY'] = 2;
  assert(folded.length == 1 && folded['key'] == 2);
  assert(
    folded.keys.single == 'Key' && folded[''] == null && folded[1] == null,
  );
  // Only a query asks whether a key is valid, so any key can be added.
  folded[''] = 3;
  assert(folded.length == 2 && folded[''] == null && folded.values.last == 3);
  final checked = HashSet<int>(isValidKey: (key) => key != 2)..addAll([1, 2]);
  assert(checked.length == 2 && !checked.contains(2) && checked.contains(1));
  // What was added so is found when it is added again.
  assert(!checked.add(2) && checked.length == 2);
  assert(folded.putIfAbsent('', () => 4) == 3 && folded.length == 2);
  assert(folded.update('', (value) => value + 1) == 4 && folded.length == 2);

  final a = _Same();
  final b = _Same();
  assert(<_Same, int>{a: 1, b: 2}.length == 1);
  final identities = Map<_Same, int>.identity()
    ..[a] = 1
    ..[b] = 2;
  assert(identities.length == 2 && identities[b] == 2);
  // No key of another type is the very object that is there.
  final byIdentity = Map<int, int>.identity()..[1] = 2;
  assert(byIdentity[1.0] == null && byIdentity['1'] == null);
  // A constant makes its table at the first lookup, of whatever type the key is.
  assert(const {1: 'a'}[1.0] == 'a' && const {1, 2}.contains(2.0));
  assert(const {1: 'a'}['1'] == null && ints.keys.contains(1.0) == false);
  assert(<int>{1}.lookup(1.0) == 1 && <int>{1}.remove(1.0));
}

class _Same() {
  @override
  int get hashCode => 7;
  @override
  bool operator ==(Object other) => other is _Same;
}

void _updates() {
  for (final map in <Map<int, int>>[
    {1: 1},
    SplayTreeMap.of({1: 1}),
    _Pairs()..[1] = 1,
  ]) {
    assert(
      map.putIfAbsent(1, () => 5) == 1 && map.putIfAbsent(2, () => 5) == 5,
    );
    assert(map.update(1, (x) => x + 1) == 2);
    assert(map.update(3, (x) => 0, ifAbsent: () => 9) == 9);
    assert(_throws<ArgumentError>(() => map.update(4, (x) => x)));
    map.updateAll((key, value) => key + value);
    assert(_isList(map.values, [3, 7, 12]) && map.containsValue(7));
    map.addEntries([const MapEntry(0, 0)]);
    // The function may change the map.
    assert(
      map.putIfAbsent(6, () {
                for (var i = 6; i < 40; i++) {
                  map[i] = i;
                }
                return 1;
              }) ==
              1 &&
          map[6] == 1,
    );
    assert(map.length == 38);
  }
}

void _concurrent() {
  for (final map in <Map<int, int>>[
    {1: 1, 2: 2},
    SplayTreeMap.of({1: 1, 2: 2}),
  ]) {
    for (final walk in <void Function()>[
      () => map.forEach((key, value) => map[key + 10] = 0),
      () {
        for (final key in map.keys) {
          map.remove(key);
        }
      },
      () => map.update(2, (value) {
        map.clear();
        return value;
      }),
    ]) {
      assert(_throws<ConcurrentModificationError>(walk));
    }
  }
  // A set may not change as long as another element is to come or to be asked.
  for (final make in <Set<int> Function()>[
    () => {1, 2, 3},
    () => SplayTreeSet.of([1, 2, 3]),
  ]) {
    final set = make();
    void grow(int x) => set.add(x + 10);
    for (final walk in <void Function()>[
      () => set.forEach(grow),
      () => set.any((x) => !set.remove(x)),
      () => set.every((x) => set.add(x + 20)),
    ]) {
      assert(_throws<ConcurrentModificationError>(walk));
    }
    final met = <int>[];
    assert(make().any((x) => (met..add(x)).length == 2) && met.last == 2);
    assert(!make().every((x) => x < 2) && make().every((x) => x > 0));
    (make()..remove(2)).forEach(met.add);
    assert(_isList(met, [1, 2, 1, 3]));
  }
  // A comparison that removes what it compares leaves nothing to find.
  final keys = <_Clearing, int>{};
  keys[_Clearing(keys)] = 1;
  assert(_throws<ConcurrentModificationError>(() => keys[_Clearing(keys)]));
  assert(keys.isEmpty);
  // A hash that grows the table leaves the key to be looked for in the new one.
  for (var seed = 0; seed < 64; seed++) {
    final filled = <Object, int>{-1: -1};
    final key = _Filling(filled, seed);
    filled[key] = seed;
    assert(filled.length == 102 && filled[key] == seed && filled[99] == 99);
  }
  // A new value for a key that is there changes no order.
  final map = {1: 1, 2: 2};
  for (final key in map.keys) {
    map[key] = 0;
  }
  assert(_isList(map.values, [0, 0]));
  assert(
    _throws<ConcurrentModificationError>(() {
      map.removeWhere((key, value) {
        assert(key == 1);
        map[3] = 0;
        return false;
      });
    }),
  );
}

void _constants() {
  final source = {for (var i = 0; i < 20; i++) i: '$i'};
  final constant = Map<int, String>.unmodifiable(source);
  source.clear();
  assert(constant.length == 20 && constant[7] == '7' && constant[20] == null);
  final view = UnmodifiableMapView({1: 'b'});
  for (final map in <Map<int, String>>[constant, view]) {
    for (final change in <void Function()>[
      () => map[1] = 'a',
      () => map.remove(1),
      () => map.putIfAbsent(1, () => 'a'),
      () => map.updateAll((key, value) => value),
      () => map.removeWhere((key, value) => false),
      map.clear,
    ]) {
      assert(_throws<UnsupportedError>(change));
    }
  }
  final set = Set<int>.unmodifiable([3, 1, 3]);
  assert(_isList(set, [3, 1]) && set.contains(1) && !set.contains(2));
  assert(_throws<UnsupportedError>(() => set.add(4)));
  assert(set.toSet().add(4));
  final casts = <num, Object>{1: 'a'}.cast<int, String>();
  casts[2] = 'b';
  assert(casts[2] == 'b' && _isList(casts.keys, [1, 2]));
  final wide = <int, double>{1: 0.5}.cast<Object, Object>();
  for (final change in [
    () => wide['a'] = 1.5,
    () => wide[1] = 'a',
    () => wide.putIfAbsent(2, () => 'a'),
    () => wide.putIfAbsent('a', () => 1.5),
    () => wide.update(1, (_) => 'a'),
    () => wide.updateAll((_, _) => 'a'),
  ]) {
    assert(_throws<TypeError>(change) && wide.length == 1 && wide[1] == 0.5);
  }
  assert(wide.update(1, (value) => (value as double) + 1) == 1.5);
  assert(wide.update(2, (value) => value, ifAbsent: () => 2.5) == 2.5);
  assert(wide.putIfAbsent(2, () => 3.5) == 2.5 && _isList(wide.keys, [1, 2]));
  final fixed = Map<int, int>.unmodifiable({1: 2}).cast<Object, Object>();
  for (final change in [
    () => fixed.putIfAbsent(1, () => 3),
    () => fixed.update(1, (_) => throw StateError('')),
    () => fixed.updateAll((_, _) => throw StateError('')),
  ]) {
    assert(_throws<UnsupportedError>(change));
  }
}

void _trees() {
  final map = SplayTreeMap<int, String>((a, b) => b - a);
  for (var i = 0; i < 100; i += 10) {
    map[i] = '$i';
  }
  assert(map.firstKey() == 90 && map.lastKey() == 0);
  assert(map.lastKeyBefore(45) == 50 && map.firstKeyAfter(50) == 40);
  assert(map.lastKeyBefore(90) == null && map.firstKeyAfter(0) == null);
  assert(map[10.0] == null && map['a'] == null);
  assert(_throws<TypeError>(() => SplayTreeMap<Object, int>()[_Same()] = 1));
  final values = map.values.iterator..moveNext();
  final entries = map.entries.iterator..moveNext();
  map[90] = 'changed';
  assert(values.current == '90' && values.moveNext() && values.current == '80');
  assert(entries.current.key == 90 && entries.current.value == '90');
  final set = SplayTreeSet<String>((a, b) => a.length - b.length)
    ..addAll(['ccc', 'a', 'bb', 'b']);
  assert(_isList(set, ['a', 'bb', 'ccc']) && set.lookup('x') == 'a');
  assert(!set.toSet().add('y') && set.first == 'a' && set.last == 'ccc');
}

/// Gives only what MapBase asks for.
class _Pairs() extends MapBase<int, int> {
  final List<int> _keys = [];
  final List<int> _values = [];

  @override
  Iterable<int> get keys => _keys;
  @override
  int? operator [](Object? key) {
    final at = _keys.indexOf(key as int);
    return at < 0 ? null : _values[at];
  }

  @override
  void operator []=(int key, int value) {
    final at = _keys.indexOf(key);
    if (at >= 0) {
      _values[at] = value;
      return;
    }
    _keys.add(key);
    _values.add(value);
  }

  @override
  int? remove(Object? key) {
    final at = _keys.indexOf(key as int);
    if (at < 0) return null;
    _keys.removeAt(at);
    return _values.removeAt(at);
  }

  @override
  void clear() {
    _keys.clear();
    _values.clear();
  }
}

final class _Clearing(final Map<_Clearing, int> _map) {
  @override
  int get hashCode => 1;

  @override
  bool operator ==(Object other) {
    _map.clear();
    return true;
  }
}

final class _Filling(final Map<Object, int> _map, final int _seed) {
  var _filled = false;

  @override
  int get hashCode {
    if (!_filled) {
      _filled = true;
      for (var i = 0; i < 100; i++) {
        _map[i] = i;
      }
    }
    return _seed;
  }

  @override
  bool operator ==(Object other) => identical(this, other);
}

void _ofUsers() {
  final pairs = _Pairs()..addAll({1: 2, 3: 4});
  assert('$pairs' == '{1: 2, 3: 4}' && pairs.length == 2);
  pairs.removeWhere((key, value) => value == 2);
  assert(_isList(pairs.values, [4]) && pairs.isNotEmpty);
}

void _sets() {
  for (final set in <Set<int>>[{}, HashSet(), SplayTreeSet()]) {
    assert(set.add(1) && !set.add(1));
    set.addAll([2, 3, 4]);
    assert(set.containsAll([1, 4]) && !set.containsAll([1, 5]));
    assert(_isList(set.union({5}), [1, 2, 3, 4, 5]));
    assert(_isList(set.intersection({2, 9, 4}), [2, 4]));
    assert(_isList(set.difference({2, 9}), [1, 3, 4]));
    set.retainAll([4, 'a', 1.0]);
    assert(set.contains(4) && set.length == (set is SplayTreeSet ? 1 : 2));
    set
      ..addAll([6, 7, 8])
      ..removeWhere((x) => x.isEven);
    assert(set.contains(7) && !set.contains(6) && set.remove(7));
    set.removeAll([1]);
    assert(set.isEmpty && '$set' == '{}');
    set.addAll([1, 2]);
    assert(_throws<ConcurrentModificationError>(() => set.forEach(set.remove)));
  }
  final set = {'a', 'b'};
  assert(set.lookup('b') == 'b' && set.lookup('c') == null);
  assert(set.first == 'a' && set.last == 'b' && set.elementAt(1) == 'b');
  assert(set.join() == 'ab' && set.map((x) => '$x$x').contains('bb'));
  assert('$set' == '{a, b}' && set.skip(1).single == 'b');
  final wide = <Object>{1}.cast<int>()..add(2);
  assert(_isList(wide.toSet()..add(3), [1, 2, 3]) && wide.length == 2);
  final objects = {1}.cast<Object>();
  assert(_throws<TypeError>(() => objects.add('a')) && objects.length == 1);
}

bool _isList(Iterable<Object?> actual, Iterable<Object?> expected) {
  final rest = actual.iterator;
  for (final element in expected) {
    if (!rest.moveNext() || rest.current != element) return false;
  }
  final ends = !rest.moveNext() && !rest.moveNext();
  return ends && actual.length == expected.length;
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}

/// Removes the newest of keys that collide, again and again, and all of them.
void _newest() {
  final set = LinkedHashSet<int>(
    equals: (a, b) => a == b,
    hashCode: (key) => key % 3,
  );
  final map = <int, int>{}, keys = <int>[];
  final random = Random(5);
  for (var step = 0; step < 4000; step++) {
    final key = random.nextInt(9);
    if (random.nextInt(40) == 0) {
      set.clear();
      map.clear();
      keys.clear();
    } else if (random.nextInt(3) > 0) {
      assert(set.add(key) == !keys.contains(key));
      map[key] = key;
      if (!keys.contains(key)) keys.add(key);
    } else if (keys.isNotEmpty) {
      final last = random.nextBool() ? keys.last : keys.first;
      assert(set.remove(last) && map.remove(last) == last);
      keys.remove(last);
    }
    assert(_isList(set, keys) && _isList(map.values, keys));
    for (var key = 0; key < 9; key++) {
      assert(set.contains(key) == keys.contains(key));
      assert(map[key] == (keys.contains(key) ? key : null));
    }
  }
}

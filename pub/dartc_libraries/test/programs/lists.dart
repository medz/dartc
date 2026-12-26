import 'dart:collection';
import 'dart:math';

void main() {
  _creation();
  _growth();
  _ranges();
  _searching();
  _searchingAll();
  _ends();
  _refusals();
  _sorting();
  _views();
  _casts();
  _text();
  _ofUsers();
}

void _creation() {
  assert(_isList(List.filled(3, 'a'), ['a', 'a', 'a']));
  assert(_isList(List.generate(4, (i) => i * i), [0, 1, 4, 9]));
  assert(List<int>.empty().isEmpty);
  assert(_isList(List<int>.from(<num>[1, 2]), [1, 2]));
  assert(_throws<TypeError>(() => List<int>.from(<num>[1, 2.5])));
  assert(_isList(List.unmodifiable({3, 1}), [3, 1]));
  assert(_throws<RangeError>(() => List.filled(-1, 0)));
  final source = [1, 2, 3];
  final copy = List.of(source);
  source[0] = 9;
  assert(copy[0] == 1);
  // Each copy holds what the source had, whatever the memory held before.
  for (var i = 0; i < 20000; i++) {
    final texts = ['$i', null, 'x'];
    final all = texts.toList(growable: false), some = texts.sublist(1);
    final none = texts.sublist(3)..add('y');
    assert(all[0] == '$i' && all[1] == null && all.length == 3);
    assert(some[0] == null && some[1] == 'x' && some.length == 2);
    assert(none.single == 'y');
  }
}

/// The members of a list that read its length themselves.
// The calls of `forEach` and the negated `isEmpty` are what is tested.
// ignore_for_file: avoid_function_literals_in_foreach_calls, prefer_is_not_empty
void _ends() {
  for (final list in [
    <int>[],
    List<int>.empty(),
    const <int>[],
    List<int>.unmodifiable(const []),
  ]) {
    assert(list.isEmpty && !list.isNotEmpty);
    assert(_throws<StateError>(() => list.last));
    list.forEach((_) => throw StateError('An empty list has no element'));
  }
  for (final list in [
    [1, 2],
    List.of([1, 2], growable: false),
    const [1, 2],
    List<int>.unmodifiable([1, 2]),
    _Pair(),
  ]) {
    assert(!list.isEmpty && list.isNotEmpty && list.last == 2);
    final seen = <int>[];
    list.forEach(seen.add);
    assert(_isList(seen, [1, 2]));
  }
  // The room that a list has past its length holds no last element.
  final shrunk = [1, 2, 3]..length = 1;
  assert(shrunk.last == 1);
  final grown = [1];
  assert(
    _throws<ConcurrentModificationError>(
      () => grown.forEach((x) => grown.add(x)),
    ),
  );
  final cut = [1, 2];
  assert(
    _throws<ConcurrentModificationError>(
      () => cut.forEach((_) => cut.removeLast()),
    ),
  );
}

class _Pair() extends ListBase<int> {
  @override
  int get length => 2;
  @override
  set length(int value) => throw UnsupportedError('A pair');
  @override
  int operator [](int index) => index + 1;
  @override
  void operator []=(int index, int value) => throw UnsupportedError('A pair');
}

void _growth() {
  final list = <int>[];
  for (var i = 0; i < 1000; i++) {
    list.add(i);
  }
  assert(list.length == 1000 && list[999] == 999);
  list
    ..length = 3
    ..addAll(list)
    ..insert(0, 7)
    ..insertAll(7, list.where((x) => x > 1));
  assert(_isList(list, [7, 0, 1, 2, 0, 1, 2, 7, 2, 2]));
  assert(list.removeAt(0) == 7 && list.removeLast() == 2);
  assert(list.remove(1) && !list.remove(5));
  assert(_isList(list, [0, 2, 0, 1, 2, 7, 2]));
  list.removeWhere((x) => x == 2);
  assert(_isList(list, [0, 0, 1, 7]));
  list.retainWhere((x) => x > 0);
  assert(_isList(list, [1, 7]));

  final holes = <String?>['a'];
  holes.length = 3;
  assert(_isList(holes, ['a', null, null]));
  holes
    ..length = 0
    ..length = 1;
  assert(holes[0] == null);
  assert(_throws<Error>(() => list.length = 3));
  assert(list.length == 2);

  // The first room of a list is null wherever nothing is put yet.
  assert(_isList(<int?>[]..length = 3, [null, null, null]));
  assert(_isList(<double?>[]..length = 2, [null, null]));
  assert(_isList(<bool?>[]..length = 2, [null, null]));
  assert(_isList(<(int, int)?>[]..length = 2, [null, null]));
  final bits = <bool>[];
  bits.add(true);
  assert(_isList(bits, [true]));
  final pairs = <(int, String)>[];
  pairs.add((1, 'a'));
  assert(_isList(pairs, [(1, 'a')]));
}

void _ranges() {
  final list = List.generate(8, (i) => i);
  // The ranges may overlap in either direction.
  assert(
    _isList(List.of(list)..setRange(2, 6, list), [0, 1, 0, 1, 2, 3, 6, 7]),
  );
  list.setRange(1, 7, list, 0);
  assert(_isList(list, [0, 0, 1, 2, 3, 4, 5, 7]));
  list.setRange(0, 5, list, 3);
  assert(_isList(list, [2, 3, 4, 5, 7, 4, 5, 7]));
  list.replaceRange(1, 3, [9, 9, 9]);
  assert(_isList(list, [2, 9, 9, 9, 5, 7, 4, 5, 7]));
  list.replaceRange(0, 6, list.reversed.take(2));
  assert(_isList(list, [7, 5, 4, 5, 7]));
  list.removeRange(1, 3);
  assert(_isList(list, [7, 5, 7]));
  list.fillRange(0, 2, 1);
  list.setAll(2, [3]);
  assert(_isList(list, [1, 1, 3]) && _isList(list.sublist(1), [1, 3]));
  assert(_isList(list + [4], [1, 1, 3, 4]));
  assert(_throws<RangeError>(() => list.sublist(2, 1)));
  assert(_throws<RangeError>(() => list.removeRange(0, 4)));
  assert(_throws<RangeError>(() => list.setAll(2, [1, 2])));
  assert(_throws<StateError>(() => list.setRange(0, 3, [1])));
  assert(_throws<TypeError>(() => list.fillRange(0, 1)));
  final target = [0, 0, 0];
  List.copyRange(target, 1, [5, 6, 7], 1);
  assert(_isList(target, [0, 6, 7]));
  // Each element has to fit, whatever the types of the lists say.
  final integers = [0, 6, 7];
  final List<num> narrow = integers;
  List.copyRange<num>(narrow, 1, [8, 9]);
  List.copyRange<num>(narrow, 1, narrow, 0, 2);
  assert(_isList(integers, [0, 0, 8]));
  List.copyRange<num>(narrow, 0, narrow, 1);
  assert(_isList(integers, [0, 8, 8]));
  assert(_throws<TypeError>(() => List.copyRange<num>(narrow, 0, [1, 1.5])));
  final odd = [1, 3, 5, 7].where((value) => value > 1);
  final filled = [0, 0, 7]..setRange(0, 2, odd, 1);
  assert(_isList(filled, [5, 7, 7]));
  assert(_throws<StateError>(() => filled.setRange(0, 3, odd, 1)));
  filled.setRange(1, 3, [1, 2, 3].cast<int>(), 1);
  assert(_isList(filled, [5, 2, 3]));
  // A view reads what the list itself writes.
  filled.setRange(1, 3, filled.cast<int>());
  assert(_isList(filled, [5, 5, 2]));
  filled.setRange(0, 2, filled.cast<int>(), 1);
  assert(_isList(filled, [5, 2, 2]));
  // A range does not fail when the list gets shorter.
  final range = target.getRange(1, 3);
  target.removeLast();
  assert(_isList(range, [6]));
}

void _searching() {
  final list = [1, 2, 3, 2, 1];
  assert(list.indexOf(2) == 1 && list.indexOf(2, 2) == 3);
  assert(list.lastIndexOf(2) == 3 && list.lastIndexOf(2, 2) == 1);
  assert(list.indexWhere((x) => x > 2) == 2 && list.indexOf(1, 5) == -1);
  assert(list.lastIndexWhere((x) => x > 2, 1) == -1);
  assert(list.contains(3) && !list.contains(4));
  assert(list.lastWhere((x) => x < 3) == 1);
  assert(list.singleWhere((x) => x == 3) == 3);
  assert(_throws<StateError>(() => list.singleWhere((x) => x == 2)));
  assert(_throws<StateError>(() => <int>[].first));
  assert(_throws<StateError>(() => <int>[].last = 1));
  assert(_throws<IndexError>(() => list[5]));
  assert(_throws<IndexError>(() => list[-1] = 0));
}

final class _Point(final int x) {
  @override
  bool operator ==(Object other) => other is _Point && other.x == x;
  @override
  int get hashCode => x;
}

class _Plain();
class _Plainer() extends _Plain;

/// Every list finds of every value what a loop with `==` does.
void _searchingAll() {
  final plain = [_Plain(), _Plainer(), _Plain(), _Plain(), _Plainer()];
  final held = [1, 2];
  final points = [_Point(2), _Point(1), _Point(1)];
  final values = <Object?>[
    ...[null, 1, 2, 1.0, 2.5, double.nan, 1 << 62, true, false],
    ...['a', 'bb', '\u4e00', '', 'a longer text', 'a longer test'],
    ...points,
    ...plain,
    ...[(1, 'a'), (2, 'b'), int, held, held.add, _searchingAll],
  ];
  for (final list in <List<Object?>>[
    values,
    values.reversed.toList(),
    plain,
    points,
    <int>[3, 1, 2, 1],
    <int?>[3, null, 1],
    <double>[2.5, 1, double.nan],
    <double?>[null, 2.5],
    <num>[1, 2.5],
    <bool?>[null, false],
    <String>['bb', 'a', '', '\u4e00', 'a'],
    <(int, String)>[(2, 'b'), (1, 'a')],
    <Function>[_searchingAll, held.add],
    <Object>[plain[0], 1, plain[2], _Point(1), 'a', plain[1], plain[4]],
    List.filled(3, plain[2]),
  ]) {
    for (final value in values) {
      var first = -1, last = -1;
      for (var i = list.length - 1; i >= 0; i--) {
        if (list[i] != value) continue;
        first = i;
        if (last < 0) last = i;
      }
      assert(list.indexOf(value) == first && list.lastIndexOf(value) == last);
      assert(list.contains(value) == first >= 0);
      assert(
        first < 0 ||
            list.indexOf(value, first + 1) ==
                (first == last
                    ? -1
                    : list.sublist(first + 1).indexOf(value) + first + 1),
      );
    }
  }
  // An equality that adds the element is an error before that one is found.
  for (final Object sought in [_Plain(), 'text']) {
    final list = <Object>[];
    list.add(_Adding(list, sought));
    assert(_throws<ConcurrentModificationError>(() => list.contains(sought)));
    assert(list.length == 2 && list.indexOf(sought) == 1);
  }
}

/// Equal to nothing, and adds [_element] to [_list] when it is asked.
class _Adding(final List<Object> _list, final Object _element) {
  @override
  int get hashCode => 0;

  @override
  bool operator ==(Object other) {
    _list.add(_element);
    return false;
  }
}

void _refusals() {
  final fixed = List.filled(2, 0);
  fixed[1] = 5;
  final constant = List<int>.unmodifiable([1, 2]);
  for (final list in <List<int>>[
    fixed,
    constant,
    List.of(fixed, growable: false),
  ]) {
    for (final change in <void Function()>[
      () => list.add(1),
      () => list.addAll([]),
      () => list.insert(0, 1),
      () => list.insertAll(0, []),
      () => list.remove(1),
      () => list.removeAt(0),
      () => list.removeLast(),
      () => list.removeWhere((_) => false),
      () => list.replaceRange(0, 0, []),
      () => list.length = 2,
      list.clear,
    ]) {
      assert(_throws<UnsupportedError>(change));
    }
  }
  assert(_isList(fixed, [0, 5]));
  assert(_throws<UnsupportedError>(() => constant[0] = 1));
  assert(_throws<UnsupportedError>(() => constant.sort()));
}

void _sorting() {
  final random = Random(3);
  for (final length in [0, 1, 2, 11, 12, 13, 100, 1000]) {
    final numbers = List.generate(length, (_) => random.nextInt(50) - 25);
    // The sort of the machine words and the one with calls agree.
    final sorted = List.of(numbers)..sort();
    final called = List.of(numbers)..sort((a, b) => a.compareTo(b));
    assert(_isList(sorted, called));
    for (var i = 1; i < length; i++) {
      assert(sorted[i - 1] <= sorted[i]);
    }
    for (var value = -25; value < 25; value++) {
      bool isValue(int number) => number == value;
      assert(sorted.where(isValue).length == numbers.where(isValue).length);
    }
  }
  final doubles = [double.nan, 1.5, 0.0, -0.0, double.negativeInfinity, -2.5];
  doubles.sort();
  assert('$doubles' == '[-Infinity, -2.5, -0.0, 0.0, 1.5, NaN]');
  final words = ['b', 'aa', '', 'a'];
  assert(_isList(words..sort(), ['', 'a', 'aa', 'b']));
  assert(
    _isList(words..sort((a, b) => b.length - a.length), ['aa', 'a', 'b', '']),
  );
  final mixed = <num>[2, 1.5, -1]..sort();
  assert(_isList(mixed, [-1, 1.5, 2]));
  final shuffled = List.generate(20, (i) => i)..shuffle(random);
  assert(_isList(shuffled..sort(), List.generate(20, (i) => i)));
}

void _views() {
  final list = [1, 2, 3, 4];
  assert(_isList(list.reversed, [4, 3, 2, 1]));
  assert(_isList(list.skip(1).take(2), [2, 3]));
  assert(_isList(list.take(3).skip(2), [3]));
  assert(list.skip(9).isEmpty && list.skip(1).last == 4);
  assert(_throws<RangeError>(() => list.take(-1)));
  assert(_isList(list.map((x) => '$x').toList(), ['1', '2', '3', '4']));
  assert(list.map((x) => x * x).elementAt(2) == 9);
  final map = list.asMap();
  assert(map[1] == 2 && map[4] == null && map.length == 4);
  assert(_isList(map.keys, [0, 1, 2, 3]) && map.containsKey(3));
  assert(_throws<UnsupportedError>(() => map[0] = 1));
  final growing = [1], keys = growing.asMap().keys;
  growing.add(2);
  assert(_isList(keys, [0, 1]) && keys.last == 1);
  final view = UnmodifiableListView(list);
  list[0] = 8;
  assert(view.first == 8 && _throws<UnsupportedError>(() => view.add(1)));
  for (final walk in <void Function()>[
    () => list.forEach(list.add),
    () {
      for (final _ in list) {
        list.removeLast();
      }
    },
  ]) {
    assert(_throws<ConcurrentModificationError>(walk));
  }
}

void _casts() {
  final numbers = <num>[1, 2];
  final ints = numbers.cast<int>();
  ints.add(3);
  assert(_isList(numbers, [1, 2, 3]));
  numbers.add(1.5);
  assert(ints[2] == 3 && _throws<TypeError>(() => ints[3]));
  final various = <Object>{'a', 1, 'b', 2};
  for (final cast in <Iterable<int>>[
    Set.castFrom(various),
    Queue.castFrom(Queue.of(various)),
  ]) {
    assert(cast.elementAt(1) == 1 && cast.last == 2);
    assert(_throws<TypeError>(() => cast.elementAt(2)));
  }
  final wide = <int>[1].cast<Object>();
  assert(_throws<TypeError>(() => wide.add('a')) && wide.length == 1);
  wide.addAll([2, 3, 4]);
  for (final change in [
    () => wide[0] = 'a',
    () => wide.insert(0, 'a'),
    () => wide.insertAll(1, [5, 'a']),
    () => wide.replaceRange(0, 2, [5, 'a']),
    () => wide.setAll(0, ['a']),
    () => wide.cast<String>().add('a'),
  ]) {
    assert(_throws<TypeError>(change) && _isList(wide, [1, 2, 3, 4]));
  }
  wide
    ..insertAll(1, [5, 6])
    ..setRange(0, 2, wide, 1)
    ..replaceRange(4, 6, [7])
    ..sort((a, b) => (b as int) - (a as int));
  assert(_isList(wide, [7, 6, 6, 5, 2]));
  final pairs = [(1, 2)].cast<Object>()..add((3, 4));
  assert(pairs.last == (3, 4) && _throws<TypeError>(() => pairs.add((1, 'a'))));
  final mixed = <Object>[1, 'a'];
  mixed.cast<int>()
    ..insertAll(0, [2, 3])
    ..replaceRange(0, 2, [4])
    ..setRange(0, 1, [0, 4], 1);
  assert(_isList(mixed, [4, 1, 'a']));
  final fixed = List<int>.unmodifiable([1]).cast<Object>();
  assert(_throws<UnsupportedError>(() => fixed.addAll([])));
  // The list takes any value, but its elements are integers.
  final open = _Open().cast<Object>();
  assert(_throws<TypeError>(() => open.add('a')) && open.isEmpty);
  assert(_throws<TypeError>(() => open.addAll(['a', 1])) && open.isEmpty);
}

class _Open() extends ListBase<int> {
  final List<Object?> _all = [];
  @override
  int get length => _all.length;
  @override
  set length(int value) => _all.length = value;
  @override
  int operator [](int index) => _all[index] as int;
  @override
  void operator []=(int index, Object? value) => _all[index] = value;
  @override
  void add(Object? element) => _all.add(element);
}

void _text() {
  final list = <Object?>[1, 'a', null];
  assert('$list' == '[1, a, null]' && list.join('-') == '1-a-null');
  list.add(list);
  assert('$list' == '[1, a, null, [...]]');
  final set = <Object?>{};
  set.addAll([list, set, (1, 2)]);
  assert('$set' == '{[1, a, null, [...]], {...}, (1, 2)}');
  assert('${<int>[]} ${<int>{}} ${<int>[7]} ${<int>{7}}' == '[] {} [7] {7}');

  final failing = <Object?>[];
  failing.add(_Text(() => throw 'no text'));
  assert(_throws<String>(failing.toString));
  // What failed before is not taken for a list within itself.
  failing[0] = 1;
  assert('$failing' == '[1]');
  failing.insert(0, _Text(() => '${failing..length = 0}'));
  assert(_throws<ConcurrentModificationError>(failing.toString));
}

final class _Text(final String Function() _text) {
  @override
  String toString() => _text();
}

/// Gives only what ListBase asks for.
class _Bits() extends ListBase<bool> {
  int _bits = 0;
  @override
  int length = 0;

  @override
  bool operator [](int index) => _bits >> index & 1 != 0;
  @override
  void operator []=(int index, bool value) =>
      _bits = _bits & ~(1 << index) | (value ? 1 : 0) << index;
  @override
  void add(bool element) => this[length++] = element;
}

void _ofUsers() {
  final bits = _Bits()..addAll([true, false, true, true]);
  bits
    ..insert(1, true)
    ..removeAt(0)
    ..insertAll(2, [false, false]);
  assert(_isList(bits, [true, false, false, false, true, true]));
  bits.replaceRange(1, 4, [true]);
  assert(_isList(bits, [true, true, true, true]));
  bits.setRange(0, 3, [false, true, false, true], 1);
  assert(_isList(bits, [true, false, true, true]));
  bits.removeWhere((bit) => bit);
  assert(_isList(bits, [false]) && bits.toList().length == 1);
}

bool _isList(Iterable<Object?> actual, Iterable<Object?> expected) {
  final rest = actual.iterator;
  for (final element in expected) {
    if (!rest.moveNext() || rest.current != element) return false;
  }
  return !rest.moveNext() && actual.length == expected.length;
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}

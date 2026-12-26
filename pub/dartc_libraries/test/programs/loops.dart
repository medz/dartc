import 'dart:collection';
import 'dart:typed_data';

/// A loop over a list whose class only the run tells, for each way in which a
/// list can hold its elements.
void main() {
  _numbers();
  _objects();
  _records();
  _open();
  _changes();
  _once();
  _indexed();
  _casts();
  _typed();
}

/// [elements] in lists of every kind, of which two are a user's.
List<List<T>> _lists<T>(List<T> elements) => [
  elements,
  List.of(elements, growable: false),
  List.unmodifiable(elements),
  elements.cast<T>(),
  _Users(elements),
  _Stepping(elements),
  UnmodifiableListView(elements),
];

base class _Users<E>(final List<E> _held) extends ListBase<E> {
  @override
  int get length => _held.length;

  @override
  set length(int value) => _held.length = value;

  @override
  E operator [](int index) => _held[index];

  @override
  void operator []=(int index, E value) => _held[index] = value;

  @override
  void add(E element) => _held.add(element);
}

/// Has an iterator of its own.
final class _Stepping<E>(super._held) extends _Users<E> {
  @override
  Iterator<E> get iterator => _Steps(_held);
}

final class _Steps<E>(final List<E> _held) implements Iterator<E> {
  int _at = -1;

  @override
  E get current => _held[_at];

  @override
  bool moveNext() => ++_at < _held.length;
}

/// Whether [walk], a loop in code for [E], meets [elements] in each list.
void _meets<E>(List<E> elements, String Function(List<E>) walk) {
  for (final list in _lists(elements)) {
    assert(walk(list) == elements.join(' '));
  }
  assert(walk(<Never>[]) == '');
}

String _ints(List<int> list) => [for (final x in list) '$x'].join(' ');
String _doubles(List<double> list) => [for (final x in list) '$x'].join(' ');
String _bools(List<bool> list) => [for (final x in list) '$x'].join(' ');
String _nums(List<num> list) => [for (final x in list) '$x'].join(' ');
String _someInts(List<int?> list) => [for (final x in list) '$x'].join(' ');
String _ids(List<_Id> list) => [for (final x in list) '${x.value}'].join(' ');

void _numbers() {
  _meets([1, -2, 1 << 62], _ints);
  _meets([1.5, -0.0], _doubles);
  _meets([true, false], _bools);
  _meets<num>([1, 2.5], _nums);
  _meets([1, 2], _nums);
  _meets([0.5], _nums);
  _meets([1, null], _someInts);
  _meets([1, 2], _someInts);
  _meets([null, null], _someInts);
  _meets([_Id(3), _Id(4)], _ids);
}

extension type const _Id(int value) {}

class const _Node(final int value) {
  @override
  String toString() => 'n$value';
}

final class const _Leaf(super.value) extends _Node;

String _nodes(List<_Node> list) =>
    [for (final x in list) 'n${x.value}'].join(' ');
String _someNodes(List<_Node?> list) =>
    [for (final x in list) x == null ? 'null' : 'n${x.value}'].join(' ');
String _texts(List<String> list) =>
    [for (final x in list) x.substring(0)].join(' ');
String _someTexts(List<String?> list) => [for (final x in list) '$x'].join(' ');
String _any(List<Object?> list) => [for (final x in list) '$x'].join(' ');
String _called(List<int Function()> list) =>
    [for (final x in list) '${x()}'].join(' ');

void _objects() {
  _meets([const _Node(1), const _Leaf(2)], _nodes);
  _meets([const _Leaf(3)], _nodes);
  _meets([const _Node(1), null], _someNodes);
  _meets([null], _someNodes);
  _meets(['a', 'bc'], _texts);
  _meets(['a', null], _someTexts);
  _meets([null], _someTexts);
  _meets([1, 'a', null, (1, 2)], _any);
  _meets([1, 2], _any);
  _meets([true], _any);
  _meets([0.5], _any);
  for (final list in _lists([() => 1, () => 2])) {
    assert(_called(list) == '1 2');
  }
}

String _pairs(List<(int, int)> list) =>
    [for (final (a, b) in list) '${(a, b)}'].join(' ');
String _named(List<(int, _Node)> list) =>
    [for (final (a, b) in list) '($a, n${b.value})'].join(' ');
String _loose(List<(num, _Node?)> list) =>
    [for (final (a, b) in list) '${(a, b)}'].join(' ');
String _some(List<(String?, int)> list) =>
    [for (final (a, b) in list) '${(a, b)}'].join(' ');
String _bothSome(List<(String?, String?)> list) =>
    [for (final (a, b) in list) '${(a, b)}'].join(' ');
String _wide(List<(Object, int)> list) =>
    [for (final (a, b) in list) '${(a, b)}'].join(' ');
String _inner(List<((String, int), int)> list) =>
    [for (final ((a, b), c) in list) '${((a, b), c)}'].join(' ');
String _nested(List<((int, bool), _Node)> list) =>
    [for (final ((a, b), c) in list) '(($a, $b), n${c.value})'].join(' ');
String _somePairs(List<(int, int)?> list) =>
    [for (final x in list) '$x'].join(' ');

void _records() {
  _meets([(1, 2), (3, 4)], _pairs);
  _meets([(1, const _Node(2))], _named);
  _meets([(1, const _Leaf(2)), (3, const _Leaf(4))], _named);
  _meets<(num, _Node?)>([(1.5, null), (1, const _Node(2))], _loose);
  _meets([(1, null), (2, null)], _loose);
  _meets([(0.5, const _Leaf(2))], _loose);
  // Null has a way of its own in a record.
  _meets<(String?, int)>([('a', 7), (null, 7)], _some);
  _meets([(null, 7)], _some);
  _meets([('a', 7)], _some);
  _meets<(String?, String?)>([(null, 'x'), (null, null)], _bothSome);
  _meets([(null, null)], _bothSome);
  _meets([(1, 2)], _wide);
  _meets([(1.5, 2)], _wide);
  _meets([('a', 2)], _wide);
  _meets([(('a', 1), 2)], _inner);
  _meets([((1, true), const _Node(2))], _nested);
  _meets([(1, 2), null], _somePairs);
  _meets([(1, 2)], _somePairs);
  _meets([null], _somePairs);
}

String _generic<T>(List<T> list) => [for (final x in list) '$x'].join(' ');
String _bounded<T extends _Node?>(List<T> list) =>
    [for (final x in list) x == null ? 'null' : 'n${x.value}'].join(' ');

void _open() {
  _meets<Object?>([1, 'a'], _generic);
  _meets([1, 2], _generic<int>);
  _meets([1, 2], _generic<Object>);
  _meets(['a'], _generic<Object>);
  _meets([(1, 'a')], _generic<(int, String)>);
  _meets([const _Leaf(1)], _bounded<_Node>);
  _meets([const _Leaf(1), null], _bounded);
}

/// [Changing the length](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/list.dart#L106-L114)
/// of a list between two steps of a loop fails, unless it is restored.
void _changes() {
  for (final change in <void Function(List<_Node>)>[
    (list) => list.add(const _Node(9)),
    (list) => list.removeLast(),
    (list) => list.clear(),
  ]) {
    for (final at in [1, 2, 3]) {
      _isRefused([const _Node(1), const _Node(2), const _Node(3)], at, change);
      _isRefused(
        _Users([const _Node(1), const _Node(2), const _Node(3)]),
        at,
        change,
      );
    }
  }
  final list = [const _Node(1), const _Node(2)];
  final values = <int>[];
  for (final node in list) {
    values.add(node.value);
    list[1] = const _Node(7);
    list.add(list.removeLast());
  }
  assert(values.join(' ') == '1 7');
  // Its elements can have moved meanwhile.
  var total = 0;
  for (final node in list) {
    total = total * 10 + node.value;
    list
      ..addAll([for (var i = 0; i < 100; i++) const _Node(0)])
      ..length = 2;
  }
  assert(total == 17);
  // Nothing asks after the loop is left.
  for (final _ in list) {
    list.clear();
    break;
  }
}

/// The loop ends at the element of value [at], where [change] is made.
void _isRefused(List<_Node> list, int at, void Function(List<_Node>) change) {
  var met = 0;
  try {
    for (final node in list) {
      met++;
      if (node.value == at) change(list);
    }
    assert(false);
  } on ConcurrentModificationError {
    assert(met == at);
  }
}

/// A loop evaluates what it goes through once, also if it changes the variable
/// that gave it.
void _once() {
  var asked = 0;
  List<_Node> nodes(bool isUsers) {
    asked++;
    final list = [const _Node(1), const _Node(2), const _Node(3)];
    return isUsers ? _Users(list) : list;
  }

  for (final isUsers in [false, true]) {
    var list = nodes(isUsers);
    final values = <int>[];
    for (final node in list) {
      list = const [];
      if (node.value == 2) continue;
      values.add(node.value);
    }
    assert(values.join(' ') == '1 3');
    for (final node in nodes(isUsers)) {
      if (node.value == 2) break;
    }
  }
  assert(asked == 4);
}

String _places<T>(Iterable<T> source) =>
    [for (final (i, x) in source.indexed) '$i$x'].join(' ');

void _hasPlaces<T>(List<T> elements, String places) {
  for (final list in _lists(elements)) {
    assert(_places<T>(list) == places);
  }
}

void _indexed() {
  _hasPlaces<int>([5, 6], '05 16');
  _hasPlaces<num>(<int>[5, 6], '05 16');
  _hasPlaces<Object?>([5, null], '05 1null');
  _hasPlaces<double?>([2.5, null], '02.5 1null');
  _hasPlaces<(int, String)>([(1, 'a'), (2, 'b')], '0(1, a) 1(2, b)');
  assert(_places({'a', 'b'}) == '0a 1b' && _places(<int>[]) == '');
  assert(_places([1, 2, 3].skip(1).indexed) == '0(0, 2) 1(1, 3)');
  final Iterable<(num, Object)> wide = <int>[7, 8].indexed;
  final seen = <Object>[];
  for (var (i, x) in wide) {
    if (i == 0) continue;
    i += 0.5;
    seen.add((i, x));
  }
  assert(seen.single == (1.5, 8));
  final list = ['a', 'b', 'c'], made = <String Function()>[];
  outer:
  for (final (i, x) in list.indexed) {
    for (final (j, y) in list.indexed) {
      if (j > i) continue outer;
      if (i == 2) break outer;
      made.add(() => '$i$x$j$y');
    }
  }
  assert(made.map((f) => f()).join(' ') == '0a0a 1b0a 1b1b');
  var fails = false;
  try {
    for (final (_, x) in list.indexed) {
      list.add(x);
    }
  } on ConcurrentModificationError {
    fails = true;
  }
  assert(fails);
}

/// What a loop over [source] as [T] meets, up to an element of another type.
String _seen<T>(Iterable<Object?> source) {
  final seen = StringBuffer();
  try {
    for (final x in source.cast<T>()) {
      seen.write('$x ');
    }
  } on TypeError {
    seen.write('!');
  }
  return '$seen';
}

/// As [_seen], where the loop takes any object.
String _seenAsObjects<T>(Iterable<Object?> source) {
  final seen = StringBuffer();
  final Iterable<Object?> cast = source.cast<T>();
  try {
    for (final x in cast) {
      seen.write('$x ');
    }
  } on TypeError {
    seen.write('!');
  }
  return '$seen';
}

void _casts() {
  assert(_seen<int>([1, 2]) == '1 2 ' && _seen<int>(<Object?>[]) == '');
  assert(_seen<int>([1, 'a', 2]) == '1 !' && _seen<int>([1, null]) == '1 !');
  assert(_seen<int?>([1, null]) == '1 null ');
  assert(_seen<num>(<int>[1]) == '1 ' && _seen<num>([1, 2.5]) == '1 2.5 ');
  assert(_seen<double>(<double>[0.5]) == '0.5 ');
  assert(_seen<String>({'a', 'b', 3}) == 'a b !');
  assert(_seen<String>(_Stepping(<Object>['a', 3])) == 'a !');
  assert(_seen<(int, String)>([(1, 'a'), (1, 2)]) == '(1, a) !');
  assert(_seenAsObjects<int>([1, 'a']) == '1 !');
  assert(_seenAsObjects<String>(['a', 1]) == 'a !');
  assert(_seenAsObjects<int?>([1, null, 0.5]) == '1 null !');
  final List<num> list = [1, 2, 3];
  var sum = 0, fails = false;
  for (final x in list.cast<int>()) {
    if (x == 2) continue;
    sum += x;
  }
  assert(sum == 4);
  try {
    for (final x in list.cast<int>()) {
      list.add(x);
    }
  } on ConcurrentModificationError {
    fails = list.length == 4;
  }
  assert(fails);
}

/// Loops over lists of a fixed length, which hold their numbers in their own
/// way.
void _typed() {
  final bytes = Uint8List.fromList([1, 0x80, 255, 4]);
  assert([for (final x in bytes) x].join(' ') == '1 128 255 4');
  final signed = Int8List.sublistView(bytes, 1, 3);
  assert([for (final x in signed) x].join(' ') == '-128 -1');
  final fixed = signed.asUnmodifiableView();
  assert([for (final x in fixed) x].join(' ') == '-128 -1');
  final doubles = Float32List.fromList([0.5, -2]);
  assert([for (final x in doubles) x].join(' ') == '0.5 -2.0');
  final lanes = Int32x4List(2)..[1] = Int32x4(1, 2, 3, 4);
  assert([for (final x in lanes) x.w].join(' ') == '0 4');
  for (final _ in Int64List(0)) {
    assert(false);
  }
  // The loop keeps its list, and reads each element at its turn.
  var words = Uint16List.fromList([1, 2, 3, 4]);
  final seen = <int>[], made = <int Function()>[];
  for (final x in words) {
    if (x == 2) continue;
    seen.add(x);
    made.add(() => x);
    if (x == 9) break;
    words[2] = 9;
    words = Uint16List(1);
  }
  assert(seen.join(' ') == '1 9');
  assert(made.map((f) => f()).join(' ') == '1 9');
}

import 'dart:collection';

void main() {
  _laziness();
  _unreadElements();
  _adapters();
  _walks();
  _ranges();
  _reductions();
  _extensions();
  _casts();
  _text();
}

/// The numbers from one to [count]. Counts those that were asked for.
class _Numbers(final int count) extends Iterable<int> {
  int asked = 0;
  @override
  Iterator<int> get iterator => _NumberIterator(this);
}

class _NumberIterator(final _Numbers _source) implements Iterator<int> {
  @override
  int current = 0;
  @override
  bool moveNext() {
    if (current == _source.count) return false;
    _source.asked++;
    current++;
    return true;
  }
}

/// Counts how often the elements of a list are read.
class _Read(final List<int> _elements) extends Iterable<int> {
  int read = 0;
  @override
  Iterator<int> get iterator => _ReadIterator(this);
}

class _ReadIterator(final _Read _source) implements Iterator<int> {
  int _index = -1;
  @override
  bool moveNext() => ++_index < _source._elements.length;
  @override
  int get current {
    _source.read++;
    return _source._elements[_index];
  }
}

/// An element that is passed over is not read.
void _unreadElements() {
  final numbers = _Read([1, 2, 3, 4]);

  /// Whether [action] gives [result] and reads that many elements.
  bool reads(int count, Object? result, Object? Function() action) {
    numbers.read = 0;
    return action() == result && numbers.read == count;
  }

  assert(reads(1, 3, () => numbers.skip(2).first));
  assert(reads(1, 4, () => numbers.skip(3).single));
  assert(reads(1, 4, () => numbers.skip(1).skip(2).first));
  assert(reads(0, true, () => numbers.skip(9).isEmpty));
  assert(reads(1, 3, () => numbers.elementAt(2)));
  assert(reads(1, 4, () => numbers.elementAtOrNull(3)));
  assert(reads(0, null, () => numbers.elementAtOrNull(4)));
  assert(reads(2, 3, () => numbers.skip(1).take(2).last));
  assert(_throws<IndexError>(() => numbers.elementAt(4)));
  final iterator = numbers.skip(5).iterator;
  assert(!iterator.moveNext() && !iterator.moveNext());

  assert([1, 2].lastOrNull == 2 && <int>[].lastOrNull == null);
  assert([1, 2, 3].skip(1).first == 2 && [1, 2].skip(3).isEmpty);
  assert(_isList([1, 2, 3].where((x) => true).skip(2), [3]));
  assert(_isList([1, 2, 3].where((x) => true).skip(4), []));
}

void _laziness() {
  final numbers = _Numbers(10);
  final evens = numbers.where((x) => x.isEven).map((x) => x * x);
  assert(numbers.asked == 0 && evens.first == 4 && numbers.asked == 2);
  assert(evens.length == 5 && evens.elementAt(2) == 36);
  numbers.asked = 0;
  assert(_isList(numbers.take(3), [1, 2, 3]) && numbers.asked == 3);
  assert(numbers.contains(2) && numbers.asked == 5 && numbers.isNotEmpty);
}

void _adapters() {
  final numbers = _Numbers(5);
  assert(_isList(numbers.skip(3), [4, 5]) && numbers.skip(7).isEmpty);
  assert(_isList(numbers.skip(1).take(9).skip(2), [4, 5]));
  assert(_isList(numbers.takeWhile((x) => x < 3), [1, 2]));
  assert(_isList(numbers.skipWhile((x) => x != 4), [4, 5]));
  assert(
    _isList(numbers.expand((x) => List.filled(x % 3, x)), [1, 2, 2, 4, 5, 5]),
  );
  assert(_isList(numbers.take(1).followedBy([7, 8]), [1, 7, 8]));
  assert(_isList([1, 'a', 2.5, 'b'].whereType<String>(), ['a', 'b']));
  assert(_isList(Iterable.generate(3, (i) => i * 2), [0, 2, 4]));
  assert(
    Iterable<int>.generate(-1).isEmpty && const Iterable<int>.empty().isEmpty,
  );
  assert(
    _isList(Iterable.withIterator(() => numbers.iterator), numbers.toList()),
  );
  assert(_throws<RangeError>(() => numbers.skip(-1)));
  assert(_throws<RangeError>(() => numbers.elementAt(5)));
}

/// Every iterator over a list or over anything else gives the same elements,
/// stays at its end, and finds out that the list changed.
void _walks() {
  final views = <String, Iterable<Object?> Function(Iterable<int> source)>{
    'map': (source) => source.map((x) => x),
    'where': (source) => source.where((x) => true),
    'whereType': (source) => source.whereType<int>(),
    'expand': (source) => source.expand((x) => [x]),
    'followedBy': (source) => source.followedBy(const []),
    'followed by': (source) => const <int>[].followedBy(source),
    'takeWhile': (source) => source.takeWhile((x) => true),
    'skipWhile': (source) => source.skipWhile((x) => false),
    'take': (source) => source.where((x) => true).take(9),
    'skip': (source) => source.where((x) => true).skip(0),
    'cast': (source) => source.cast<Object>(),
    'indexed': (source) => source.indexed.map((entry) => entry.$2),
    'reversed': (source) => source.toList().reversed.toList().reversed,
  };
  for (final MapEntry(key: name, value: view) in views.entries) {
    for (final source in <Iterable<int>>[
      [1, 2, 3],
      _Numbers(3),
      {1, 2, 3},
    ]) {
      assert(_isList(view(source), [1, 2, 3]), name);
      final iterator = view(source).iterator;
      for (var i = 0; i < 3; i++) {
        assert(iterator.moveNext() && iterator.current == i + 1, name);
      }
      assert(!iterator.moveNext() && !iterator.moveNext(), name);
    }
    if (name == 'reversed') continue;
    final list = [1, 2, 3], iterator = view(list).iterator;
    assert(iterator.moveNext(), name);
    list.add(4);
    assert(_throws<ConcurrentModificationError>(iterator.moveNext), name);
  }
  final reversed = [1, 2, 3], iterator = reversed.reversed.iterator;
  assert(iterator.moveNext() && iterator.current == 3);
  reversed.length = 2;
  assert(_throws<ConcurrentModificationError>(iterator.moveNext));
  final last = reversed.reversed.iterator;
  assert(last.moveNext() && last.moveNext() && !last.moveNext());
  reversed.add(3);
  assert(_throws<ConcurrentModificationError>(last.moveNext));
  // The code for lists does not read a view that is a list.
  assert(_isList(UnmodifiableListView(reversed).reversed, [3, 2, 1]));
  assert(_isList(<int>[].reversed, []));

  // A list can hold its elements in another way than its static type tells.
  final large = 1 << 62;
  const pairs = [(1, 2), (3, 4)];
  for (final List<Object?> list in <List<Object?>>[
    <int>[1, large],
    <int?>[1, null],
    <double>[0.5, -0.0],
    <bool>[true, false],
    <(int, int)>[...pairs],
    <String>['a', 'b'],
    <Object?>[1, null],
  ]) {
    assert(_isList(list.map((x) => x), list));
    assert(_isList(list.where((x) => true), list));
    assert(_isList(list.cast<Object?>(), list));
    assert(_isList(list.reversed, [list[1], list[0]]));
    assert(_isList(list.indexed, [(0, list[0]), (1, list[1])]));
  }
}

void _ranges() {
  const most = 0x7FFFFFFFFFFFFFFF;
  final list = [1, 2, 3, 4, 5];
  for (final numbers in [list, _Numbers(5), list.where((x) => true)]) {
    assert(_isList(numbers.skip(1).take(most), [2, 3, 4, 5]));
    assert(numbers.skip(1).skip(most).isEmpty);
    assert(_isList(numbers.take(4).skip(1).take(2), [2, 3]));
    assert(_isList(numbers.skip(2).take(1).take(3), [3]));
  }
  final range = list.skip(1).take(3);
  assert(range.length == 3 && range.last == 4 && range.elementAt(1) == 3);
  list.length = 2;
  assert(_isList(range, [2]) && range.length == 1);

  // What is skipped is not converted.
  final lines = ['size', '4', '5'].map(int.parse).skip(1);
  assert(_isList(lines, [4, 5]) && lines.first == 4 && lines.length == 2);
}

void _reductions() {
  final numbers = _Numbers(4);
  assert(numbers.reduce((a, b) => a * b) == 24);
  assert(numbers.fold('', (text, x) => '$text$x') == '1234');
  assert(numbers.join(',') == '1,2,3,4' && _Numbers(0).join(',') == '');
  assert(numbers.first == 1 && numbers.last == 4);
  assert(numbers.every((x) => x > 0) && !numbers.any((x) => x > 4));
  assert(numbers.firstWhere((x) => x > 2) == 3);
  assert(numbers.firstWhere((x) => x > 5, orElse: () => -1) == -1);
  assert(numbers.lastWhere((x) => x < 3) == 2);
  assert(numbers.singleWhere((x) => x == 2) == 2);
  assert(_throws<StateError>(() => numbers.single));
  assert(_throws<StateError>(() => _Numbers(0).single));
  assert(_throws<StateError>(() => _Numbers(0).reduce((a, b) => a)));
  assert(_isList(numbers.toSet(), [1, 2, 3, 4]));
}

void _extensions() {
  final numbers = _Numbers(2);
  assert(_isList(numbers.indexed, [(0, 1), (1, 2)]));
  assert(numbers.firstOrNull == 1 && _Numbers(0).firstOrNull == null);
  assert(numbers.lastOrNull == 2 && numbers.singleOrNull == null);
  // One walk finds the last, so a test runs once for each element.
  var tested = 0;
  final odd = _Numbers(4).where((x) => ++tested > 0 && x.isOdd);
  assert(odd.lastOrNull == 3 && tested == 4);
  assert(_Numbers(4).where((x) => x > 4).lastOrNull == null);
  assert([1, 2].lastOrNull == 2 && <int>[].lastOrNull == null);
  assert({1: 2}.values.lastOrNull == 2 && <int>{}.lastOrNull == null);
  assert([1, 2].map((x) => -x).lastOrNull == -2);
  // A view that reads only the last element of its source still does.
  var converted = 0;
  final negated = _Numbers(4).where((x) => x > 1).map((x) => ++converted - x);
  assert(negated.lastOrNull == -3 && converted == 1);
  tested = 0;
  final late = _Numbers(4).skipWhile((x) => ++tested > 0 && x < 3);
  assert(late.lastOrNull == 4 && tested == 3);
  assert(numbers.elementAtOrNull(1) == 2 && numbers.elementAtOrNull(2) == null);
  assert(_isList(<int?>[1, null, 2].nonNulls, [1, 2]));
}

void _casts() {
  final numbers = _Numbers(2).cast<Object>().cast<int>();
  assert(numbers.reduce((a, b) => a + b) == 3);
  assert(_throws<TypeError>(() => numbers.cast<String>().first));
}

void _text() {
  assert('${_Numbers(3)}' == '(1, 2, 3)');
  assert(
    '${_Numbers(40)}' == '(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, ..., 39, 40)',
  );
  assert('${_Numbers(1000)}'.endsWith(', ...)'));
  assert(Iterable.iterableToFullString(_Numbers(2), '<', '>') == '<1, 2>');
}

bool _isList(Iterable<Object?> actual, List<Object?> expected) {
  final elements = actual.toList();
  if (elements.length != expected.length) return false;
  for (var i = 0; i < elements.length; i++) {
    if (elements[i] != expected[i]) return false;
  }
  return true;
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}

import 'dart:collection';

void main() {
  _laziness();
  _adapters();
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

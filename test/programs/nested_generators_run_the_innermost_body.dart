/// A `yield*` in a generator lets the body behind it give the elements, however
/// deep they are nested, and goes on behind it once that has ended or failed.
/// [Yield-Each](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19711-L19764)
library;

import 'dart:collection';

final _log = <String>[];

Iterable<int> down(int depth) sync* {
  yield depth;
  if (depth > 0) yield* down(depth - 1);
  yield -depth;
}

Iterable<int> fails(int depth) sync* {
  try {
    yield depth;
    if (depth == 0) throw StateError('end');
    yield* fails(depth - 1);
    _log.add('not reached');
  } finally {
    _log.add('left $depth');
  }
}

Iterable<int> catches() sync* {
  try {
    yield* fails(2);
  } on StateError catch (error) {
    _log.add(error.message);
    yield 100;
    yield* down(1);
  }
  yield 101;
}

final class Counted extends IterableBase<int> {
  final int _count;
  Counted(this._count);
  @override
  Iterator<int> get iterator => _CountedIterator(_count);
}

final class _CountedIterator implements Iterator<int> {
  int _left;
  _CountedIterator(this._left);
  @override
  int get current => _left;
  @override
  bool moveNext() {
    if (_left == 3) throw StateError('three');
    return --_left >= 0;
  }
}

Iterable<Object?> mixes() sync* {
  yield* const <int>[];
  yield* [1, 2];
  yield* Counted(2);
  yield* {'a': 1}.keys;
  yield* down(1).map((value) => value * 10);
  yield* const Iterable<String>.empty();
  yield* down(0);
  try {
    yield* Counted(5);
  } on StateError catch (error) {
    yield error.message;
  }
}

Iterable<int> tree(int low, int high) sync* {
  if (low >= high) return;
  final middle = (low + high) ~/ 2;
  yield* tree(low, middle);
  yield middle;
  yield* tree(middle + 1, high);
}

Iterable<double> halves(int count) sync* {
  for (var i = 0; i < count; i++) {
    yield i / 2;
  }
}

Iterable<num> widened() sync* {
  yield* down(1);
  yield* halves(3);
  yield 0.5;
}

Iterable<Object?> anything() sync* {
  yield* widened();
  yield* halves(2);
  yield* const <Null>[null];
}

Iterable<T> twice<T>(Iterable<T> Function() make) sync* {
  yield* make();
  yield* make();
}

Iterable<int> shared(Iterable<int> values) sync* {
  yield* values;
  yield* values;
}

void main() {
  print(down(3).toList());
  print(catches().toList());
  print(_log);
  print(mixes().toList());
  print(tree(0, 20).join(' '));
  print(anything().toList());
  print(twice(() => halves(2)).toList());
  print(twice<num>(() => down(0)).toList());
  print(shared(down(1)).toList());

  // Two walks of one iterable do not share where they are.
  final values = down(2), first = values.iterator, second = values.iterator;
  first
    ..moveNext()
    ..moveNext();
  second.moveNext();
  print([first.current, second.current]);
  first.moveNext();
  second.moveNext();
  print([first.current, second.current]);

  // An error goes through every body, and all of them have ended then.
  final failing = fails(1).iterator, seen = <Object>[];
  for (var i = 0; i < 5; i++) {
    try {
      seen.add(failing.moveNext() ? failing.current : 'over');
    } on StateError catch (error) {
      seen.add(error.message);
    }
  }
  print(seen);

  // A loop that ends early leaves the bodies where they are.
  _log.clear();
  for (final value in fails(3)) {
    if (value == 1) break;
  }
  print(_log);

  final ended = down(0).iterator;
  while (ended.moveNext()) {}
  print([ended.moveNext(), ended.moveNext()]);
}

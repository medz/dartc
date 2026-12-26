/// Objects under numbers that stay the same as long as they are there.
library;

import 'package:dartc_libraries/primitives.dart';

/// Whoever writes or removes an element has its number from [add].
final class Table<E>() {
  Storage<E?> _elements = Storage<E?>.empty();

  /// The first [_freeCount] are numbers that were given back. There is room for
  /// those of all elements.
  Storage<int> _free = Storage<int>.empty();
  var _length = 0;
  var _freeCount = 0;

  /// Null if nothing has the number, even one that this never gave out.
  E? operator [](int index) => index < _length ? _elements[index] : null;

  void operator []=(int index, E element) => _elements[index] = element;

  int add(E element) {
    final int index;
    if (_freeCount > 0) {
      index = _free[--_freeCount];
    } else {
      index = _length;
      if (index == _elements.length) _grow();
      _length = index + 1;
    }
    _elements[index] = element;
    return index;
  }

  void _grow() {
    final length = 2 * _length + 2;
    _elements = _elements.grow(length, _length, true);
    _free = _free.grow(length, 0, true);
  }

  void remove(int index) {
    _elements[index] = null;
    _free[_freeCount++] = index;
  }
}

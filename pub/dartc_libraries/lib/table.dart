/// Objects under numbers that stay the same as long as they are there.
library;

final class Table<E extends Object>() {
  final _elements = <E?>[];
  final _free = <int>[];

  E? operator [](int index) => _elements[index];

  int add(E element) {
    if (_free.isEmpty) {
      _elements.add(element);
      return _elements.length - 1;
    }
    final index = _free.removeLast();
    _elements[index] = element;
    return index;
  }

  void remove(int index) {
    _elements[index] = null;
    _free.add(index);
  }
}

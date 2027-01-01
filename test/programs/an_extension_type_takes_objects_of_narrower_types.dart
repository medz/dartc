// A member of an extension type gets any object that its representation type
// admits, as a list of integers where that is one of objects.
extension type Table<T>(List<T> items) {
  T at(int i) => items[i];
  void put(T item) => items.add(item);
  List<T> twice(int times) =>
      times == 0 ? [...items] : [...Table<T>(items).twice(times - 1), at(0)];
}

extension type Box<T>(Cell<T> cell) {
  Object? nested(int depth) =>
      depth == 0 ? cell.value : [Box(cell).nested(depth - 1), cell.value];
}

class Cell<T>(final T value);

void main() {
  print(Table<String>(['a', 'b']).at(1));
  print(Table<Object>(<int>[1, 2]).at(1));
  print(Table<Object>(<double>[1.5, 2.5]).at(1));
  print(Table<num>(<int>[3, 4]).at(1));

  print(Table<String>(['x', 'y']).twice(1));
  print(Table<Object>(<int>[1, 2]).twice(1));
  print(Table<Object?>(<double?>[null, 2.5]).twice(1));

  print(Box<String>(Cell('c')).nested(1));
  print(Box<Object>(Cell<int>(7)).nested(1));
  print(Box<Object>(Cell<double>(7.5)).nested(1));
  print(Box<Object>(Cell<(int, double)>((1, 2.5))).nested(1));

  final numbers = <int>[1];
  Table<String>(['a']).put('b');
  try {
    Table<Object>(numbers).put('c');
  } on TypeError {
    print(numbers);
  }
}

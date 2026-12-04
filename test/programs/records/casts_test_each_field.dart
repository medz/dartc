// Casts to record types that the program only knows when it runs.
class Box<T> {
  final items = <T>[];
  void put(Object? value) => items.add(value as T);
}

void tryPut<T>(Object? value) {
  try {
    Box<T>().put(value);
    print('kept $value');
  } on TypeError {
    print('refused $value');
  }
}

void main() {
  tryPut<(num, String)>((1, 'a')); // expect: kept (1, a)
  tryPut<(num, String)>((1.5, 'b')); // expect: kept (1.5, b)
  tryPut<(num, String)>(('a', 1)); // expect: refused (a, 1)
  tryPut<(num, String)>((1, 'a', 2)); // expect: refused (1, a, 2)
  tryPut<(num, String?)>((2, null)); // expect: kept (2, null)
  tryPut<(num, String)>((2, null)); // expect: refused (2, null)
  tryPut<({int x, int y})>((x: 1, y: 2)); // expect: kept (x: 1, y: 2)
  tryPut<({int x, int y})>((x: 1, z: 2)); // expect: refused (x: 1, z: 2)
  tryPut<(int, {String name})>((3, name: 'n')); // expect: kept (3, name: n)
  tryPut<((int, int), Object)>(((1, 2), 'o')); // expect: kept ((1, 2), o)
  tryPut<((int, int), Object)>(((1, 'x'), 'o')); // expect: refused ((1, x), o)
  tryPut<(int, int)?>(null); // expect: kept null
  tryPut<(int, int)>(null); // expect: refused null
  tryPut<Record>((1, 2)); // expect: kept (1, 2)
  tryPut<(int,)>((1,)); // expect: kept (1)
  tryPut<(int,)>(1); // expect: refused 1
}

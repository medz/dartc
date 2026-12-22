// Lists stay shared through fields, captures, results, joins and other lists.

final class Shelf(var List<int> items) {
  final List<bool> marks = [];

  void put(int value) {
    items.add(value);
    marks.add(value.isEven);
  }

  List<int> swap(List<int> other) {
    final old = items;
    items = other;
    return old;
  }
}

List<int> ones(int n) => List<int>.filled(n, 1, growable: true);

int twice(int Function(int) f) {
  f(2);
  return f(2);
}

int marked(List<bool> list) {
  var n = 0;
  for (var i = 0; i < list.length; i++) {
    if (list[i]) n++;
  }
  return n;
}

void main(List<String> args) {
  final n = args.length;
  final shelf = Shelf(ones(n + 2));
  for (var i = 0; i < 1000; i++) {
    shelf.put(i);
  }
  print('${shelf.items.length} ${marked(shelf.marks)}');
  final old = shelf.swap(<int>[8]);
  print('${old.length} ${shelf.items[0]}');

  var current = <int>[1];
  for (var i = 0; i < 3; i++) {
    if (i == 1) current = ones(4);
    current.add(i);
  }
  print(current.length);

  var seen = <int>[];
  int push(int x) {
    seen.add(x);
    return seen.length;
  }

  print(twice(push));
  seen = ones(1);
  print('${twice(push)} ${seen.length} ${seen[2]}');

  final grid = <List<int>>[];
  for (var y = 0; y < 3; y++) {
    final row = List<int>.filled(4, y);
    row[y] += 10;
    grid.add(row);
  }
  grid[1] = grid[0];
  grid[1][2]++;
  print('${grid[0][2]} ${grid[2][2]}');

  final either = n == 0 ? <int>[1, 2] : ones(1);
  final same = either;
  print('${either.length} ${either == same} ${either == <int>[1, 2]}');
  final Object typed = <int>[n];
  print('${typed is List<Object>} ${typed is List<String>}');

  final numbers = <int>[7, 8];
  // ignore: unnecessary_cast
  final cast = numbers as List<int>;
  numbers.add(9);
  // ignore: unnecessary_cast
  print('${cast.length} ${cast[1]} ${(numbers as List<int>).length}');
}

// The caller makes the values. The callee must return the same references,
// even for values with another representation in a closed program.
import 'dart:typed_data';

enum Mode() {
  first,
  second,
}

final class Container<T>(final T item);

final class Marker(final int n);

final stored = <Object?>[];

// This caller owns the list. Appending here may collect with only the
// caller's register or spill keeping the other argument alive.
Object? append(Marker marker, Object? value) {
  stored.add(marker);
  stored.add(value);
  return marker.n == 1 ? <Object?>[marker, value] : stored.last;
}

Object? outer(Object? only, Object? value, int n) {
  final result = append(Marker(n + 3), value);
  return n == -1 ? only : result;
}

int score(int n, int value) {
  if (n < 1) return value;
  return score(n - 1, value * 7 + n);
}

// Both references are live while independent scalar calls may run on workers.
Object? choose(int n, Object? a, Object? b) =>
    score(n, 0) < score(n - 1, 1) ? a : b;

double number(double n) => n;
bool flag(bool b) => b;
String text(String s) => s;
int? optional(int? n) => n;
(int, int) recordValue((int, int) p) => p;
int Function(int) callback(int Function(int) f) => f;

void main(List<String> args) {
  final items = <int>[7];
  int add(int value) => items.single + value;
  final record = (1, 2);
  final values = <Object?>[
    null,
    false,
    true,
    1,
    -1,
    0x7fffffffffffffff,
    -0.0,
    double.nan,
    'a${items.single}',
    Mode.second,
    items,
    {1, 2},
    {'x': items},
    Uint8List.fromList(items),
    add,
    Container(items),
    Container<int>,
    record,
  ];
  for (final value in values) {
    final selected = choose(0, value, items);
    final result = outer(items, value, args.length);
    if (value is Record) {
      if (result != value || selected != value) throw 'record';
    } else if (!identical(selected, value) ||
        !identical(result, value) ||
        !identical(stored.last, value)) {
      throw 'identity';
    }
  }
  final pair = outer(items, items, -2) as List;
  if (!identical(pair.last, items) ||
      !identical(pair.first, stored[stored.length - 2]) ||
      (pair.first as Marker).n != 1) {
    throw 'return';
  }
  (pair.last as List)[0] = 13;
  if (items.single != 13) throw 'alias';
  items[0] = 7;
  if ((outer([12], items, -1) as List).single != 12) throw 'sole root';
  final steps = args.isEmpty ? 12 : 24000001;
  if (!flag(identical(choose(steps, add, items), items)) ||
      optional(null) != null ||
      optional(1) != 1 ||
      !number(-0.0).isNegative ||
      !number(double.nan).isNaN ||
      text('s${items.first}') != 's7' ||
      recordValue(record) != record ||
      callback(add)(4) != 11) {
    throw 'signature';
  }
  print('ok');
}

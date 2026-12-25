// Loops over lists of any class, among them none, do what each list says.
import 'dart:typed_data';

int find(List<int> list, int value) {
  for (var i = 0; i < list.length; i++) {
    if (list[i] == value) return i;
  }
  return -1;
}

/// No trip reads [list] if [count] is zero, so it can be null then.
int sum(List<int>? list, int count) {
  var result = 0;
  for (var i = 0; i < count; i++) {
    result += list![i];
  }
  return result;
}

/// What is a list for some callers is a number for others.
int sumAny(Object? value, int count) {
  final isList = value is List<int>;
  var result = 0;
  for (var i = 0; i < count; i++) {
    if (isList) result += value[i];
  }
  return result;
}

(bool, Object?) either(int count, List<int> list) =>
    count > 0 ? (true, list) : (false, count);

/// One variable has the list or a number, and another tells which.
int sumEither(int count, List<int> list) {
  final (isFirst, value) = either(count, list);
  final isList = isFirst && value is List<int>;
  var result = 0;
  for (var i = 0; i < 3; i++) {
    if (isList) result += value[i];
  }
  return result;
}

bool same(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

/// Shrinks [list] below what the loop reads.
int shrinking(List<int> list) {
  var result = 0;
  try {
    for (var i = 0; i < 4; i++) {
      result += list[i];
      if (i == 1) list.length = 1;
    }
  } on RangeError {
    return -result;
  } on UnsupportedError {
    return result;
  }
  return result;
}

void reverse(List<Object?> list) {
  for (var i = 0, j = list.length - 1; i < j; i++, j--) {
    final first = list[i];
    list[i] = list[j];
    list[j] = first;
  }
}

void main() {
  List<int> four(int kind) => switch (kind) {
    0 => [4, 7, 2, 9],
    1 => List.unmodifiable([4, 7, 2, 9]),
    2 => List.of([4, 7, 2, 9], growable: false),
    3 => Uint8List.fromList([4, 7, 2, 9]),
    4 => Int64List.fromList([4, 7, 2, 9]),
    _ => <Object>[4, 7, 2, 9].cast<int>(),
  };
  for (var kind = 0; kind < 6; kind++) {
    final list = four(kind);
    print([find(list, 2), find(list, 3), sum(list, 4), sumAny(list, 3)]);
    print([
      for (final n in [1, 0, -9]) sumEither(n, list),
    ]);
    print([same(list, four(0)), same(four(0), list), same(list, four(kind))]);
    try {
      print(sum(list, 5));
    } on RangeError {
      print('too far');
    }
    print(shrinking(four(kind)));
    if (kind != 1) print((list..let(reverse)).join(' '));
  }
  print([sum(null, 0), sumAny(null, 3), sumAny(5, 3), sumAny(-1.5, 3)]);
  try {
    print(sum(null, 1));
  } on TypeError {
    print('no list');
  }
  final names = ['a', 'b', 'c'];
  reverse(names);
  print([
    same(names, names),
    same(names, [...names, null]),
    names,
  ]);
}

extension<T> on T {
  void let(void Function(T) body) => body(this);
}

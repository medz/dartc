// Fixed, growable and unmodifiable lists pass through the same functions.
// Each change is read back through a second reference.

int total(List<int> list) {
  var sum = 0;
  for (var i = 0; i < list.length; i++) {
    sum += list[i];
  }
  return sum;
}

String store(List<int> list, int index, int value) {
  try {
    list[index] = value;
    return 'stored';
  } on RangeError {
    return 'range';
  } on UnsupportedError {
    return 'unsupported';
  }
}

String append(List<int> list, int value) {
  try {
    list.add(value);
    return 'added';
  } on UnsupportedError {
    return 'unsupported';
  }
}

String read(List<int> list, int index) {
  try {
    return '${list[index]}';
  } on RangeError {
    return 'range';
  }
}

String removed(List<int> list) {
  try {
    return '${list.removeLast()}';
  } on RangeError {
    return 'range';
  } on UnsupportedError {
    return 'unsupported';
  }
}

void check(List<int> list) {
  final alias = list;
  print(store(list, 1, 40));
  print('${read(alias, 1)} ${read(alias, -1)} ${read(alias, alias.length)}');
  print('${store(list, -1, 0)} ${store(list, list.length, 0)}');
  print('${append(list, 5)} ${alias.length} ${total(alias)}');
  print('${removed(list)} ${alias.length} ${total(alias)}');
}

void main(List<String> args) {
  final n = args.length;
  final fixed = List<int>.filled(n + 3, 7);
  final growable = <int>[n, 2, 3];
  check(fixed);
  check(growable);
  check(List<int>.unmodifiable(growable));
  print(growable.isEmpty);
  while (growable.isNotEmpty) {
    growable.removeLast();
  }
  print('${removed(growable)} ${growable.length}');
  growable.add(9);
  growable[0] += 1;
  growable[0]++;
  print(growable[0]);
}

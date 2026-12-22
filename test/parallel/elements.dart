// The elements of a literal are independent. Changes to one list are not.

int fold(int end, int seed) {
  var x = seed;
  for (var i = 0; i < end; i++) {
    x = (x * 31 + i) & 0x7fffffff;
  }
  return x;
}

void main(List<String> args) {
  final n = int.parse(args.first);
  if (args.length == 1) {
    final list = [fold(n, 37), fold(n + 1, 53)];
    list.add(list[0] + list[1]);
    print(list[2]);
    return;
  }
  final list = <int>[];
  try {
    list.add(fold(n, 37));
    list.add(fold(n + 1, 53));
    list[2] = fold(n, 1);
  } on RangeError {
    print('${list.length} ${list[0] + list[1]}');
  }
}

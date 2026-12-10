// Both lists and both record shapes enter the same Object? parameter.
int inspect(Object? value) {
  final result = (value is List<int> ? 1 : 0) + (value is List<int>? ? 2 : 0);
  try {
    final numbers = value as List<num>;
    return result + 10 + numbers.length;
  } on TypeError {
    if (value is ({int x})) {
      return result + 20 + value.x;
    }
    return result;
  }
}

int probe(int choice) => inspect(
  choice < 0
      ? <int>[choice, 1]
      : choice == 0
      ? <String>['x']
      : choice == 1
      ? null
      : choice == 2
      ? (x: choice)
      : (y: choice),
);

int same(Object? a, Object? b) {
  final numbers = a as List<int>;
  return identical(numbers, b) ? 1 : 0;
}

int nullable(Object? value) {
  try {
    final numbers = value as List<int>?;
    return numbers == null ? 7 : numbers.length;
  } on TypeError {
    return -1;
  }
}

int withEffect(int choice) {
  try {
    final Object? value = choice < 0 ? <int>[throw 13] : const <String>[];
    return value is List<int> ? 1 : 0;
  } on int catch (marker) {
    return marker;
  }
}

void main(List<String> args) {
  print(withEffect(-1)); // expect: 13
  print(withEffect(1)); // expect: 0
  print(probe(-1)); // expect: 15
  print(probe(0)); // expect: 0
  print(probe(1)); // expect: 2
  print(probe(2)); // expect: 22
  print(probe(3)); // expect: 0
  print(probe(args.length)); // expect: 0
  final numbers = <int>[42];
  print(same(numbers, numbers)); // expect: 1
  print(same(numbers, <int>[42])); // expect: 0
  print(nullable(args.length == 0 ? null : numbers)); // expect: 7
  print(nullable(args.length == 0 ? <String>[] : numbers)); // expect: -1
}

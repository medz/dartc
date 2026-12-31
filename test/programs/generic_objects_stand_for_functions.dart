class Same {
  T call<T>(T value) => value;
}

R apply<R>(R Function(String) function) => function('a');

R Function(T) none<T, R>() {
  const functions = <Never Function(Object?)>[];
  final List<R Function(T)> made = const [_fail];
  return functions.isEmpty ? made.first : functions.first;
}

R _fail<T, R>(T value) => throw StateError('$value');

void main() {
  final same = Same();
  final int Function(int) ofNumbers = same;
  print(ofNumbers(3));
  print(apply(same).length);
  final List<String> texts = ['b', 'c'].map(same).toList();
  print(texts);
  try {
    none<int, String>()(4);
  } on StateError catch (error) {
    print(error.message);
  }
}

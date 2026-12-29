// Calls through dynamic that many functions do not fit.
Object? tell(Object? Function() call) {
  try {
    return call();
  } on NoSuchMethodError catch (e) {
    return e.runtimeType;
  } on TypeError {
    return 'type error';
  }
}

class Holder<T>() {
  final List<T> values = [];
  void add(T value) => values.add(value);
  List<R> each<R extends Object>(R Function(T) f) => [
    for (final v in values) f(v),
  ];
}

T bounded<T extends num>(T x) => x;
String pair<A, B>(A a, [B? b]) => '$A $B $a $b';
String named({required int x, String? y}) => '$x $y';

void main() {
  final ints = Holder<int>()..add(1), texts = Holder<String>()..add('a');
  var calls = 0;
  final functions = <dynamic>[
    () => 0,
    (int a) => a,
    (int a, int b) => a + b,
    (int a, [int b = 5]) => a * b,
    ([Object? a, Object? b, Object? c]) => '$a $b $c',
    ({int x = 1}) => x,
    (Object? a, {int x = 1}) => '$a $x',
    ints.add,
    texts.add,
    ints.each,
    texts.each,
    bounded,
    pair,
    named,
    () => ++calls,
    <T>() => T,
    <T>(T a) => '$T $a',
    <T, U, V>(T a) => '$T $U $V $a',
  ];
  for (final (i, f) in functions.indexed) {
    print([
      i,
      tell(() => f()),
      tell(() => f(2)),
      tell(() => f('b')),
      tell(() => f(2, 3)),
      tell(() => f(2, 3, 4)),
      tell(() => f(x: 7)),
      tell(() => f(2, x: 7)),
      tell(() => f(z: 7)),
      tell(() => f<int>()),
      tell(() => f<int>(8)),
      tell(() => f<String>('c')),
      tell(() => f<String>('c', 1)),
      tell(() => f<int, String>(9)),
      tell(() => f<int, String, bool>(9)),
      tell(() => f<int, int, int, int>()),
    ]);
  }
  print(calls);
  print([ints.values, texts.values]);
  // What fits the call is asked before what the types are.
  print(tell(() => functions[11]<String>(1, 2)));
}

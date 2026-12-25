T same<T>(T x) => x;
int next(int x) => x + 1;
int both(int x, int y) => x + y;
int named(int x, {required int by}) => x * by;
double half(double x) => x / 2;

/// The bound of a type parameter is itself one, that of the class.
final class Of<T> {
  const Of();

  List<Function> make() => [
    (T x) => x,
    <S extends T>(S s) => s,
    <S extends T>(double x, {S? s}) => x,
    <S>(T x) => <S>[],
    <A, B extends T>(A a, B b) => (a, b),
  ];
}

/// Two functions of which each call can only be of one.
void oneOfTwo(bool isFirst) {
  final f = isFirst ? same : next;
  if (f is T Function<T>(T)) print('generic ${f<int>(3)}');
  if (f is int Function(int)) print('plain ${f(3)}');
  final g = isFirst ? both : named;
  if (g is int Function(int, int)) print('both ${g(3, 4)}');
  if (g is int Function(int, {required int by})) print('named ${g(3, by: 4)}');
  final h = isFirst ? half : (String s) => '$s!';
  if (h is double Function(double)) print('half ${h(3)}');
  if (h is String Function(String)) print('text ${h('a')}');
}

String dynamically(dynamic f) {
  try {
    return '${f<int>(7)}';
  } on NoSuchMethodError {
    return 'takes something else';
  } on TypeError {
    return 'takes another type';
  }
}

void oneOfMany(Function f) {
  if (f is T Function<T>(T)) print('  any ${f<int>(3)} ${f('a')}');
  if (f is int Function(int)) print('  int ${f(3)}');
  if (f is int Function(int, {required int by})) print('  by ${f(3, by: 4)}');
  if (f is double Function(double)) print('  half ${f(3)}');
  if (f is S Function<S extends int>(S)) print('  below int ${f<int>(4)}');
  if (f is List<S> Function<S>(String)) print('  list ${f<int>('x')}');
  if (f is double Function<S extends int>(double, {S? s})) {
    print('  named ${f<int>(2.5, s: 1)}');
  }
  if (f is Object Function<A, B extends String>(A, B)) {
    print('  two ${f<int, String>(1, 'b')}');
  }
}

void main() async {
  oneOfTwo(true);
  oneOfTwo(false);
  final all = [
    same,
    next,
    both,
    named,
    half,
    ...const Of<int>().make(),
    ...const Of<String>().make(),
  ];
  for (final (i, f) in all.indexed) {
    print('$i ${dynamically(f)}');
    oneOfMany(f);
  }
  // The library calls functions with two type arguments here.
  print(await Future.wait([Future.value(1), Future(() => 2)]));
}

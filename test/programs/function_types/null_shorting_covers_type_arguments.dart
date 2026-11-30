// official: Dart 3.14 refuses `c?.m<int>`, as null shorting was not extended when type arguments became a selector in Dart 2.15 (#57, dart-lang/language#4817).
class C {
  T m<T>(T x) => x;
  C get child => this;
  C Function() next() =>
      () => this;
}

C? make(bool some) => some ? C() : null;

void main() {
  final none = make(false);
  final some = make(true);
  final f = none?.m<int>;
  print(f == null); // expect: true
  print(f?.call(7)); // expect: null
  final g = some?.m<int>;
  print(g!(7)); // expect: 7
  print(g.runtimeType); // expect: (int) => int
  int Function(int)? h = none?.m<int>;
  print(h); // expect: null
  print(none?.child.m<String>); // expect: null
  print(some?.child.m<String>.call('a')); // expect: a
  print(none?.next()().m<int>.call(4)); // expect: null
  print(some?.next()().m<int>.call(4)); // expect: 4
}

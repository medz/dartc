// official: Dart 3.14 refuses `c?.m<int>`, as null shorting was not extended when type arguments became a selector in Dart 2.15 (#57, dart-lang/language#4817).
class C {
  T m<T>(T x) => x;
  C get child => this;
  C Function() next() =>
      () => this;
}

typedef Identity = int Function(int);
C? make(bool some) => some ? C() : null;

void main() {
  final none = make(false);
  final some = make(true);
  final f = none?.m<int>;
  print(f == null);
  print(f?.call(7));
  final g = some?.m<int>;
  print(g!(7));
  print(g.runtimeType == Identity);
  int Function(int)? h = none?.m<int>;
  print(h);
  print(none?.child.m<String>);
  print(some?.child.m<String>.call('a'));
  print(none?.next()().m<int>.call(4));
  print(some?.next()().m<int>.call(4));
}

// Types that only a run knows, tested against objects of classes without type
// arguments. Their classes are spread, so no type has them all in a row.
import 'dart:async';

abstract interface class Marked() {}

abstract interface class Odd() {}

mixin Loud {}

class C0() with Loud implements Marked {}

class C1() implements Odd {}

class C2() {}

class C3() implements Marked, Odd {}

class C4() {}

class C5() with Loud implements Odd {}

class C6() implements Marked {}

class C7() implements Odd {}

class C8() {}

class C9() implements Marked, Odd {}

class C10() with Loud {}

class C11() implements Odd {}

class C12() implements Marked {}

class C13() implements Odd {}

class C14() {}

class C15() with Loud implements Marked, Odd {}

class C16() {}

class C17() implements Odd {}

class C18() implements Marked {}

class C19() implements Odd {}

class C20() with Loud {}

class C21() implements Marked, Odd {}

class C22() {}

class C23() implements Odd {}

class Ordered() implements Comparable<Ordered> {
  @override
  int compareTo(Ordered other) => 0;
}

class Holder<T>() {
  bool has(Object? value) => value is T;
  bool hasOrNull(Object? value) => value is T?;
  bool hasSoon(Object? value) => value is FutureOr<T>;
  bool hasPair(Object? value) => value is (T, int);
  bool hasPairSoon(Object? value) => value is FutureOr<(T, int)>;
  bool hasMarked(Marked value) => value is T;
  bool hasMarkedOrNull(Marked? value) => value is T;
  bool hasRecord((Object, Marked?) value) => value is T;
  bool hasComparable(Object? value) => value is Comparable<T>;
  bool hasTest(Object? value) => value is bool Function(T);
}

String bits(Iterable<bool> all) => all.map((b) => b ? '1' : '0').join();

void show<T>(String name, List<Object?> values) {
  final h = Holder<T>();
  print('$name ${bits(values.map(h.has))} ${bits(values.map(h.hasOrNull))}');
  print('  soon ${bits(values.map(h.hasSoon))}');
  final pairs = [for (final v in values) (v, 1)];
  print('  pairs ${bits(pairs.map(h.hasPair))} ${bits(pairs.map(h.has))}');
  print('  soon ${bits(pairs.map(h.hasPairSoon))}');
  print('  marked ${bits(values.whereType<Marked>().map(h.hasMarked))}');
  print(
    '  or null ${bits(<Marked?>[null, C3(), C9()].map(h.hasMarkedOrNull))}',
  );
  print('  comparable ${bits(values.map(h.hasComparable))}');
}

void main() {
  final values = <Object?>[
    C0(),
    C1(),
    C2(),
    C3(),
    C4(),
    C5(),
    C6(),
    C7(),
    C8(),
    C9(),
    C10(),
    C11(),
    C12(),
    C13(),
    C14(),
    C15(),
    C16(),
    C17(),
    C18(),
    C19(),
    C20(),
    C21(),
    C22(),
    C23(),
    Ordered(),
    null,
    1,
    'text',
    Future.value(C3()),
    [C1()],
  ];
  show<Object>('Object', values);
  show<Marked>('Marked', values);
  show<Odd>('Odd', values);
  show<Loud?>('Loud?', values);
  show<C3>('C3', values);
  show<FutureOr<Odd>>('FutureOr<Odd>', values);
  show<Ordered>('Ordered', values);
  show<Record>('Record', values);
  show<dynamic>('dynamic', values);
  show<Never>('Never', values);

  print(Holder<(Odd, Marked)>().hasRecord((C1(), C3())));
  print(Holder<(Odd, Marked)>().hasRecord((C2(), C3())));
  print(Holder<(Object, Marked?)>().hasRecord((C2(), null)));
  print(Holder<(Object, Marked)>().hasRecord((C2(), null)));
  print(Holder<FutureOr<(Odd, Object?)>>().hasRecord((C1(), null)));
  print(Holder<C3>().hasTest((Marked m) => true));
  print(Holder<Marked>().hasTest((C3 m) => true));
  print((values.first.runtimeType, C1() as dynamic).$1);
}

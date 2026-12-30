/// Parameters that only the class which inherits a member makes covariant.
class Base() {
  int last = 0;
  int add(int x) => x + 1;
  int named({int x = 0, required int y}) => x + y;
  int optional([int? x]) => x ?? -1;
  set value(int x) => last = x;
  int operator <<(int x) => x * 2;
  int plain(int x) => x;
  int any(Object? x) => 1;
}

abstract class Taker<T>() {
  int add(T x);
  int named({T x, required T y});
  int optional([T? x]);
  set value(T x);
  set last(T x);
  int operator <<(T x);
  int plain(int x);
  int any(T x);
  int addTo(T x) => add(x);
}

class Both() extends Base implements Taker<int> {
  @override
  int addTo(int x) => add(x);
}

class Below() extends Both {}

mixin Adds {
  int add(int x) => x + 1;
}

abstract class Adder<T>() {
  int add(T x);
}

class Mixed() with Adds implements Adder<int> {}

class Alias = Object with Adds implements Adder<int>;

mixin Calls {
  int add(covariant Object x);
  int own() => add('no');
}

class Called() extends Base with Calls {}

class Generic<E>() {
  E? held;
  List<E> put(E x) => [held = x];
}

abstract class Puts<A>() {
  Object? put(A x);
}

class Words() extends Generic<String> implements Puts<String> {}

class Same<E>() extends Generic<E> implements Puts<E> {}

/// A function object of what `super` has takes any object too.
class Louder() extends Both {
  Object get above => super.add;
}

mixin Takes<T> {
  int add(T x) => x is int ? x + 1 : 0;
}

abstract class TakesNum() {
  int add(covariant num x);
}

class Taken() extends Object with Takes<int> implements TakesNum {}

/// The interface of the type with the best signature is not the one that says
/// `covariant`.
abstract class Loose() extends Base {
  @override
  int plain(covariant num x);
}

abstract class Any() {
  int plain(Object x);
}

class Joined() extends Loose implements Any {}

/// `this` where its static type says less.
class Holder<T>() {
  T? held;
  void hold(T x) => held = x;
  set property(T x) => held = x;
  void asOther(Object? v) {
    final Holder<Object?> x = this;
    x.hold(v);
  }

  void setOther(Object? v) {
    final Holder<Object?> x = this;
    x.property = v;
  }

  void writeOther(Object? v) => (this as Holder<Object?>).held = v;
}

class Quiet() {
  @override
  dynamic noSuchMethod(Invocation i) => i.positionalArguments.length;
}

class Forwarding() extends Quiet implements Adder<int> {}

/// What was given to a parameter that does not take it, without an error.
final wrong = <String>[];

void fails(String name, void Function() run) {
  try {
    run();
    wrong.add(name);
  } on TypeError {
    // As it has to be.
  }
}

void check(Taker<num> t) {
  fails('add', () => t.add(2.5));
  fails('named x', () => t.named(x: 2.5, y: 1));
  fails('named y', () => t.named(y: 2.5));
  fails('optional', () => t.optional(2.5));
  fails('value', () => t.value = 2.5);
  fails('last', () => t.last = 2.5);
  fails('<<', () => t << 2.5);
  fails('addTo', () => t.addTo(2.5));
  fails('dynamic', () => (t as dynamic).add(2.5));
  fails('tear-off', () {
    final add = t.add;
    add(2.5);
  });
  print([
    t.add(1),
    t.named(y: 2),
    t.optional(),
    t << 4,
    t.any(2.5),
    t.plain(3),
  ]);
  print([(t.add)(1), t.addTo(1), t.value = 6, (t as Base).last]);
}

Object? hide(Object? o) => DateTime.now().year > 1 ? o : null;

void main() {
  check(Both());
  check(Below());
  for (final Adder<num> a in [Mixed(), Alias()]) {
    fails('mixin', () => a.add(2.5));
  }
  fails('own of a mixin', Called().own);
  final TakesNum taken = Taken();
  fails('covariant twice', () => taken.add(2.5));
  final Any joined = Joined();
  fails('merged', () => joined.plain('no'));
  final Puts<Object> words = Words(), same = Same<String>();
  fails('generic', () => words.put(1));
  fails('same variable', () => same.put(1));
  fails('noSuchMethod', () => (Forwarding() as Adder<num>).add(2.5));
  final holder = Holder<String>();
  for (final set in [holder.asOther, holder.setOther, holder.writeOther]) {
    fails('this', () => set(1));
    set('a');
  }
  print([taken.add(1), joined.plain(3), words.put('a'), same.put('b')]);
  print(wrong);

  // Only the object of a class that has the interface takes any object.
  final own = hide(Base().add), both = hide(Both().add);
  print([own is int Function(int), own is int Function(Object?)]);
  print([both is int Function(int), both is int Function(Object?)]);
  print([
    hide(Both().plain) is int Function(Object?),
    hide(Called().add) is int Function(Object?),
    hide(Louder().above) is int Function(Object?),
    hide(Both().named) is int Function({Object? x, required Object? y}),
  ]);
  final it = Both();
  print([it.add == it.add, it.add == Both().add]);
}

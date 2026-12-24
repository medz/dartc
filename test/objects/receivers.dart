// Members run for objects from every source: constructors, constants, enums,
// failed checks, messages and calls whose target only a run tells.
import 'dart:isolate';

abstract interface class Shape {
  String describe();
}

// Only another object of a class that comes later makes each of these.
final class First implements Shape {
  String describe() => 'first, ${Second().describe()}';
}

final class Second implements Shape {
  String describe() => 'second, ${[Third()].map((s) => s.describe()).single}';
}

final class Third implements Shape {
  String describe() => 'third';
}

// Nothing makes these, though each would make the other.
final class Hen implements Shape {
  Egg lay() => Egg();
  String describe() => 'hen of ${lay().describe()}';
}

final class Egg implements Shape {
  Hen hatch() => Hen();
  String describe() => 'egg of ${hatch().describe()}';
}

abstract class Base {
  const Base();
  int get size => 1;
  String text() => '$runtimeType of $size';
}

mixin Doubled on Base {
  int get size => 2 * super.size;
}

class Inherits extends Base with Doubled {}

class TornOff extends Base {
  final int size;
  TornOff(this.size);
  TornOff.named({required this.size});
  factory TornOff.made() = Redirected;
}

class Redirected extends TornOff {
  Redirected() : super(7);
}

class Applied extends Base {}

class Called extends Base {
  int call(int n) => n + size;
}

class Answers {
  dynamic noSuchMethod(Invocation i) => 'no ${i.memberName}';
}

class Constant extends Base {
  final Base? inner;
  const Constant([this.inner]);
}

class Inner extends Base {
  const Inner();
}

class Fallback extends Base {
  const Fallback();
}

String withDefault([Base base = const Fallback()]) => base.text();

enum Level implements Shape {
  low(1),
  high(9);

  final int weight;
  const Level(this.weight);
  String describe() => '$name weighs $weight';
}

class Reply extends Base {
  final int size;
  Reply(this.size);
}

class Failure implements Exception {
  String toString() => 'own failure';
}

Object caught(void Function() body) {
  try {
    body();
  } catch (e) {
    return e;
  }
  return 'nothing';
}

Shape? pick(int n) => n > 100 ? Egg().hatch() : null;

void main() async {
  final Shape first = First();
  print(first.describe());
  Shape? none = [First()].length > 5 ? pick(200) : null;
  print(none?.describe());

  print(Inherits().text());
  final torn = [TornOff.new, (int n) => TornOff.named(size: n)];
  print([for (final t in torn) t(3).text()]);
  final Base Function() made = TornOff.made;
  print(made().text());
  print((Function.apply(Applied.new, const []) as Base).text());
  dynamic called = Called();
  print(called(4));
  dynamic answers = Answers();
  print(answers.anything == null);

  print(const Constant(Inner()).inner!.text());
  print(withDefault());
  for (final Shape level in Level.values) print(level.describe());
  print(Level.values.byName('high').weight);

  final list = [1], zero = list.length - 1;
  Object text = 'a';
  print(caught(() => list[list.length]) is RangeError);
  print(caught(() => 1 ~/ zero) is UnsupportedError);
  print(caught(() => text as int) is TypeError);
  print(
    (caught(() => list.firstWhere((n) => n > 1)) as Error).stackTrace
        is StackTrace,
  );
  print(caught(() => throw Failure()));

  print((await Isolate.run<Base>(() => Reply(5))).text());
}

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('values', _testValues);
  test('equal values', _testIdentity);
  test('functions as values', _testFunctions);
  test('types above with extension types', _testErased);
  test('constructors', _testConstructors);
  test('expressions that are not constant', _testExpressions);
  test('operators that fail', _testOperators);
  test('collections', _testCollections);
  test('constant constructors', _testInitializers);
  test('places for constants', _testPlaces);
  test('annotations', _testAnnotations);
  test('annotations in functions', _testLocalAnnotations);
}

/// Each constant is a condition that has to hold.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8627-L8962)
void _testValues() => expectRules(r'''
class const Check(bool holds) {
  this : assert(holds);
}
enum Side { left, right }
const text = 'ab', number = 7, half = 0.5, large = 9007199254740993;
void main() {
  const Check(identical(Side.values, const [Side.left, Side.right]));
  const Check(large != large - 1.0 && large > large - 1.0);
  const Check(number * 2 - 1 == 13 && number ~/ 2 == 3 && number % 4 == 3);
  const Check(-number == -7 && ~number == -8 && (number << 2 | 1) == 29);
  const Check(number / 2 == 3.5 && half + 1 == 1.5 && 2 * half == 1);
  const Check(number > 6 && number >= 7 && half < 1 && !(half <= 0));
  const Check('$text$number${null}' == 'ab7null' && text.length == 2);
  const Check('a' 'b' == text && text + 'c' == 'abc');
  const Check((number > 3 ? 'more' : 'less') == 'more');
  const Check((null ?? number) == 7 && number is int && number is! String);
  const Check((number as num) == 7 && -1 >>> 60 == 15);
  const Check(number == 8); //! assertion failed
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12470-L12562)
void _testIdentity() => expectRules('''
class const Check(bool holds) {
  this : assert(holds);
}
class Point<T> {
  final T x, y;
  const Point(this.x, {required this.y});
  const Point.same(T x) : this(x, y: x);
}
class Named extends Point<int> {
  final String name;
  const Named(super.x, this.name) : super(y: 0);
}
class Wide {
  final Object? x;
  const Wide([this.x = 'text']);
}
class Narrow extends Wide {
  const Narrow([int? super.x]);
  const Narrow.text([String super.x]);
  Narrow.whole([int super.x]); //! type int needs a default value
}
enum Color(final int shade) {
  red(1), blue(2);
}
void main() {
  const Check(identical(const Point(1, y: 1), const Point.same(1)));
  const Check(!identical(const Point<num>(1, y: 1), const Point<int>.same(1)));
  const Check(identical(const [1, 2], const <int>[1, ...[2]]));
  const Check(!identical(const [1], const <num>[1]));
  const Check(identical(const {'a': 1}, const {if (true) 'a': 1}));
  const Check((1, a: 2) == (1, a: 2) && #name == #name);
  const Check(identical(#_a.b, const Symbol('_a.b')));
  const Check(!identical(#_a, const Symbol('_a')));
  const Check(Color.red != Color.blue && identical(Color.values, Color.values));
  const Check(identical(const Named(1, ''), const Named(1, '')));
  const Check(int != num && List<int> == List<int>);
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L176-L204)
void _testFunctions() => expectRules('''
class const Check(bool holds) {
  this : assert(holds);
}
T same<T>(T value) => value;
class Box<T> {
  Box.of(T value);
}
typedef Case<T> = Box<T>;
typedef Numbers<T extends num> = Box<T>;
void main() {
  const Check(same == same && identical(same<int>, same<int>));
  const Check(!identical(same<int>, same<num>));
  const Check(identical(Box<int>.of, Case<int>.of) && Box.of == Case.of);
  const Check(!identical(Box.of, Numbers.of));
  const int Function(int) own = same;
  const Check(identical(own, same<int>));
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L1432-L1449)
void _testErased() => expectRules('''
class const Check(bool holds) {
  this : assert(holds);
}
extension type const Meters(double value) {}
class Of<T> {
  const Of();
}
class OfMeters extends Of<Meters> {
  const OfMeters();
}
class const Holder<T>(final T value);
const Object any = OfMeters();
const Of<Meters> known = OfMeters();
void main() {
  const Check(any is Of<Meters> && any is Of<double> && any is! Of<int>);
  const Check(identical(any as Of<Meters>, known));
  const Holder<Of<Meters>>(OfMeters());
  const Check(identical(const Of<Meters>(), const Of<double>()));
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12470-L12562)
void _testConstructors() => expectRules('''
class Plain {}
class Range {
  final int from, to;
  const Range(this.from, this.to) : assert(from <= to, 'in order');
  const factory Range.short(int from, int to) = Range;
  Range.later(this.from) : to = from;
}
const a = Range(1, 2);
const b = Range(2, 1); //! assertion failed
const c = Range.short(2, 1); //! assertion failed
const d = Range.later(1); //! constructor is not const
const e = Plain(); //! constructor is not const
const f = new Range(1, 2); //! not a constant expression
class Self {
  final Object other;
  const Self() : other = const Self(); //! value depends on itself
}
const g = h; //! type depends on itself
const h = g; //! type depends on itself
const int? i = 2 > 1 ? null : i;
const bool j = true || j;
const bool k = false || k; //! value depends on itself
void inside<T>() {
  const [T]; //! a constant cannot use a type parameter
}
''');

void _testExpressions() {
  expect(
    () => expectRules('void main() { for (const int i in [1]) {} }'),
    throwsA(isA<ProgramFailure>()),
  );
  expectRules('''
int call() => 1;
int get read => 1;
final once = 1;
class Box {
  final int size = 1;
  const Box();
}
const a = call(); //! not a constant expression
const b = read; //! not a constant expression
const c = once; //! not a constant expression
const d = Box().size; //! not a constant expression
const e = () => 1; //! not a constant expression
const f = (1 as int?)!; //! not a constant expression
const g = [for (var i = 0; i < 2; i++) i]; //! not a constant expression
const h = 1 as String; //! constant is not of type String
void main(List<String> arguments) {
  const i = arguments; //! not a constant expression
}
extension on int {
  int operator [](int index) => index;
}
extension type const Own(int value) implements int {
  int operator +(int other) => value;
}
const j = Own(1) + 1; //! not a constant expression
const k = Own(1) - 1;
extension on Object {
  int operator -() => 42;
  int operator +(int other) => other;
  int get length => 5;
}
class Asked {
  final Object value;
  const Asked.negated(Object of) : value = -of;
  const Asked.sum(Object of) : value = of + 1;
  const Asked.length(Object of) : value = of.length;
  const Asked.other(Object of) : value = of.hashCode; //! not a constant expression
}
final l = [Asked.negated(1), Asked.sum(1), Asked.length(1)];
const m = Asked.negated(1); //! not a constant expression
const n = Asked.sum(1); //! not a constant expression
const o = Asked.length(''); //! not a constant expression
''');
}

void _testOperators() => expectRules('''
class const Own(final int value) {
  @override
  bool operator ==(Object other) => true;
  @override
  int get hashCode => 1;
}
const a = 1 ~/ 0; //! not a constant expression
const b = 1 << -1; //! not a constant expression
const c = Own(1) == Own(1); //! a constant cannot call an '==' of the program
const d = Own(1) == null;
const e = true || 1 ~/ 0 == 1;
const f = false && Own(1) == Own(2);
const g = 9223372036854775808; //! number needs more than 64 bits
const h = -9223372036854775808;
const double i = 9007199254740993; //! no double has exactly this value
const double j = 9007199254740992;
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.3/unified-collections/feature-specification.md#L633-L700)
void _testCollections() => expectRules('''
class const Own(final int value) {
  @override
  bool operator ==(Object other) => true;
  @override
  int get hashCode => 1;
}
const a = {1, 1}; //! duplicate element in a constant collection
const b = {'a': 1, 'a': 2}; //! duplicate element in a constant collection
const c = {1, ...[1]}; //! duplicate element in a constant collection
const d = {Own(1)}; //! a constant key or element cannot have its own '==' or 'hashCode'
const e = {0.5: 1}; //! a constant key or element cannot have its own '==' or 'hashCode'
const f = [Own(1), Own(1)];
const g = {if (false) 1, 1};
const h = [?null, ?1, ...?null];
const i = [if (true) 1 else 1 ~/ 0];
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4793-L4882)
void _testInitializers() => expectRules('''
int call() => 1;
class Sums {
  final int sum;
  const Sums(int a, int b) : sum = a + b;
  const Sums.other(int a) : sum = a + call(); //! not a constant expression
  const Sums.list(List<int> a) : sum = a.first; //! not a constant expression
}
class Fields {
  final int own = call(); //! not a constant expression
  const Fields();
}
class Lists {
  final List<int> all;
  const Lists(int a) : all = [a]; //! not a constant expression
}
const sum = Sums(1, 2);
class Forwards {
  const Forwards(int a);
  const Forwards.other(int a) : this(b: a); //! no parameter with this name
}
const forwards = [Forwards.other(1)];
''');

void _testPlaces() => expectRules('''
int call() => 1;
void one([int a = call()]) {} //! not a constant expression
void two(Object value) {
  switch (value) {
    case const (1 + 2):
    case > 3: //! no member '>' on Object
  }
}
void three(int value) {
  final own = 1;
  if (value case == own) {} //! not a constant expression
}
void four(int value) {
  const own = 1;
  if (value case == own) {}
  if (value case own) {}
}
enum Five {
  a(call()); //! not a constant expression
  const Five(int value);
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8363-L8402)
void _testAnnotations() => expectRules('''
class const Mark([final int value = 0]) {
  static const none = Mark();
  static final other = Mark();
}
const mark = Mark(1);
int call() => 1;
@mark @Mark() @Mark(2) @Mark.none
void one() {}
''');

void _testLocalAnnotations() => expectRules('''
class const Mark([final int value = 0]);
int call() => 1;
void one() {
  const own = Mark();
  @own
  var a = 1;
  @Mark(1)
  void two(@own int b) {}
}
void three() {
  @Mark(call()) //! not a constant expression
  var a = 1;
}
void four(int c) {
  @c //! not a constant expression
  var a = 1;
}
''');

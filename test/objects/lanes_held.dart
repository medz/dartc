import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

// Lanes in fields, variables and closures, which hold them as words.
class Body {
  Float32x4 place = Float32x4.zero(), speed;
  final Int32x4 marks;
  int steps = 0;
  Float64x2? last;
  late Float64x2 later;
  late final Int32x4 once = Int32x4(++made, 2, 3, 4);
  late final Float32x4 given;

  new(this.speed, Int32x4 other) : marks = other;
  new moving() : speed = Float32x4.splat(2), marks = Int32x4(1, 0, 1, 0) {
    place = speed * speed;
  }

  void step() {
    place += speed;
    steps++;
  }

  Float32x4 get doubled => place + place;
  set twice(Float32x4 v) => place = v + v;
}

int made = 0;

mixin Weighted {
  Float64x2 weight = Float64x2(1, 2);
  Object get general => weight;
}

class Heavy(super.speed, super.other, @override var Int32x4 marks)
    extends Body
    with Weighted {
  Object? note;
}

class Holder<T>(var T value) {
  bool isHeld(Object? other) => identical(value, other);
}

abstract class Placed() {
  Float32x4 get place;
  set place(Float32x4 v);
}

class Here() implements Placed {
  @override
  Float32x4 place = Float32x4(1, 2, 3, 4);
}

class There() implements Placed {
  String name = 'there';
  Float32x4 _place = Float32x4(5, 6, 7, 8);
  @override
  Float32x4 get place => _place + _place;
  @override
  set place(Float32x4 v) => _place = v;
}

class const Pair._(final Int32x4 a, final Int32x4 b) {
  factory(int n) => Pair._(Int32x4(n, n, n, n), Int32x4(-n, n, -n, n));
  Pair swapped() => Pair._(b, a);
}

Float32x4 plain = Float32x4(1, 1, 2, 2);
Float32x4? perhaps;
final Float64x2 first = Float64x2(made.toDouble(), 7);
late Int32x4 assigned;

String of(Float32x4 v) => '${v.x} ${v.y} ${v.z} ${v.w}';
String ofInts(Int32x4 v) => '${v.x} ${v.y} ${v.z} ${v.w}';
String ofTwo(Float64x2 v) => '${v.x} ${v.y}';

Object? same(Object? o) => o;

void fields() {
  final b = Body(Float32x4(1, 2, 3, 4), Int32x4(9, 8, 7, 6));
  for (var i = 0; i < 5; i++) {
    b.step();
  }
  print('${of(b.place)} | ${of(b.doubled)} | ${b.steps} ${ofInts(b.marks)}');
  b.twice = b.speed;
  print(of(b.place));
  print(b.last);
  b.last = Float64x2(3, 4);
  print(ofTwo(b.last!));
  try {
    print(b.later);
  } on Error {
    print('not yet');
  }
  b.later = b.last! * b.last!;
  b.later += b.later;
  print(ofTwo(b.later));
  print('${ofInts(b.once)} ${ofInts(b.once)} $made');
  b.given = b.place;
  try {
    b.given = b.speed;
  } on Error {
    print('given: ${of(b.given)}');
  }
  print(of(Body.moving().place));
  final h = Heavy(Float32x4.splat(3), Int32x4(1, 2, 3, 4), Int32x4(5, 6, 7, 8))
    ..note = b.place
    ..weight = Float64x2(8, 9);
  print('${ofInts(h.marks)} ${ofTwo(h.weight)} ${of(h.note! as Float32x4)}');
  print(ofTwo(h.general as Float64x2));
  final Body other = h;
  print(ofInts(other.marks));
  final p = Pair(3).swapped();
  print('${ofInts(p.a)} ${ofInts(p.b)}');
  for (final Placed p in [Here(), There()]) {
    p.place += p.place;
    print(of(p.place));
  }
  final dynamic d = b;
  d.place = Float32x4(1, 0, 0, 1);
  print(of(d.place as Float32x4));
  try {
    d.place = 1;
  } on TypeError {
    print('no number');
  }
}

void variables() {
  plain += Float32x4.splat(1);
  print(of(plain));
  print(perhaps == null);
  perhaps = plain;
  print(of(perhaps!));
  print(ofTwo(first));
  assigned = Int32x4(1, 2, 3, 4);
  assigned ^= assigned + assigned;
  print(ofInts(assigned));
}

void closures() {
  var sum = Float32x4.zero();
  final fixed = Int32x4(4, 3, 2, 1);
  late Float64x2 later;
  void add(Float32x4 v) => sum += v;
  final calls = <void Function()>[];
  for (var v = Float32x4.splat(1); v.x < 4; v += v) {
    calls.add(() => add(v));
    v = v + Float32x4(0, 1, 0, 0);
  }
  for (final call in calls) {
    call();
  }
  print(of(sum));
  int read() => fixed.x + fixed.w;
  print(read());
  void set() => later = Float64x2(1, sum.x);
  try {
    print(ofTwo(later));
  } on Error {
    print('not set');
  }
  set();
  print(ofTwo(later));
  Int32x4 assigned;
  if (calls.isEmpty) {
    assigned = fixed;
  } else {
    assigned = fixed + fixed;
  }
  void double() => assigned += assigned;
  double();
  print(ofInts(assigned));
}

void identities() {
  final b = Body.moving(), v = b.place;
  print([identical(b.place, b.place), b.place == v, identical(v, same(v))]);
  print(b.place.hashCode == v.hashCode);
  print([identical(same(b.place), same(b.place)), same(b.marks) == b.marks]);
  print(identical(b.place, b.speed));
  print([identical(same(b.place), 1), same(1) == b.place, same(null) == v]);
  print({b.place, v, b.speed}.length);
  print([b.place].contains(b.place));
  final h = Holder(b.marks);
  print([h.isHeld(b.marks), h.isHeld(b.place), Holder(v).isHeld(b.place)]);
  final nan = Float64x2(double.nan, -0.0);
  print([nan == Holder(nan).value, nan == Float64x2(double.nan, 0)]);
  print(identical((b.place, 1), (b.place, 1)));
}

bool isSame<T>(T a, T b) =>
    a == b && identical(a, b) && a.hashCode == b.hashCode;

/// Whether [a] and [b] are the same wherever they go.
List<bool> compared<T extends Object>(T a, T b) {
  final Object left = a, right = b;
  final dynamic one = a, other = b;
  return [
    isSame<T>(a, b),
    isSame<Object?>(left, right),
    one == other && identical(one, other) && one.hashCode == other.hashCode,
    identityHashCode(a) == identityHashCode(right),
    <T, int>{a: 1}.containsKey(b),
    <Object, int>{a: 1}[b] == 1,
    (Map<T, int>.identity()..[a] = 1).containsKey(b),
    {a}.contains(b),
    (Set<Object>.identity()..add(a)).contains(b),
    <T>[a].contains(b),
    <Object?>[a].indexOf(b) == 0,
    (a, 1) == (b, 1),
  ];
}

/// Each value comes from a field, from a list or from an expression.
void everywhere() {
  final b = Body.moving(), v = same(b.place) as Float32x4;
  final singles = Float32x4List.fromList([v]);
  print(compared(b.place, v).toSet());
  print(compared(b.place, singles[0]).toSet());
  print(compared(b.marks, Int32x4(0, 1, 0, 0) + b.marks).toSet());
  print(isSame(b.marks, b.marks));
  print(isSame(b.place, singles[0]));
  // A number that is none is the same bits, and the zeros differ in one.
  final none = Holder(Float32x4.splat(double.nan)), zero = Float32x4.zero();
  print(compared(none.value, Float32x4.splat(double.nan)).toSet());
  print(compared(zero, Float32x4.splat(-0.0)).toSet());
  // What is bound to a value is bound to its bits.
  final text = b.place.toString, other = b.marks.withX;
  print([text == b.place.toString, text == zero.toString]);
  print([other == b.marks.withX, other.hashCode == b.marks.withX.hashCode]);
  final Object scale = b.place.scale, again = same(b.place.scale)!;
  print([scale == again, scale.hashCode == again.hashCode]);
  final wide = Float64x2(double.nan, 0);
  print(compared(wide, Holder(wide).value).toSet());
  print(compared(wide, Float64x2(double.nan, -0.0)).toSet());
}

/// Where [list], which has [other] and [a] twice each, finds [b], and how many
/// values are left in a set, first without [b] and then with it.
String found<T extends Object>(List<T> list, T other, T a, T b) {
  list.setAll(0, [other, a, other, a]);
  final all = {
    for (final List<T> l in [list, list.toList(), list.toList(growable: false)])
      (
        l.contains(b),
        l.indexOf(b),
        l.lastIndexOf(b),
        l.indexOf(b, 2),
        l.toSet().length,
        {...l, b}.length,
        l.toSet().contains(b) && isSame(l[1], b),
      ),
  };
  return all.join(' and ');
}

/// Lists and sets go by the same equality as `==`, `identical` and `hashCode`.
void searched() {
  final one = Float32x4.splat(1), none = Float32x4.splat(double.nan);
  final zero = Float32x4.zero(), singles = Float32x4List(4);
  print(found(singles, zero, one, Float32x4(1, 1, 1, 1)));
  print(found(singles, zero, one.withX(1), one));
  print(found(singles, zero, none, Float32x4.splat(double.nan)));
  print(found(singles, one, zero, -zero));
  print(found(singles, one, zero, zero.withW(-0.0)));
  final ints = Int32x4List(4), four = Int32x4(1, 2, 3, 4);
  print(found(ints, Int32x4.zero(), four, four.withX(1)));
  print(found(ints, Int32x4.zero(), four, four.withW(5)));
  final set = Int32x4.bool(true, false, true, false);
  print(found(ints, four, set, set.withFlagY(false)));
  print(found(ints, four, set, set.withFlagY(true)));
  final wide = Float64x2List(4), two = Float64x2(1, 2);
  print(found(wide, Float64x2.zero(), two, two.withY(2)));
  print(found(wide, two, Float64x2(double.nan, 0), Float64x2(double.nan, 0)));
  print(
    found(wide, two, Float64x2(double.nan, 0), Float64x2(double.nan, -0.0)),
  );
}

Stream<Float32x4> placesOf(Body b) async* {
  for (var i = 0; i < 3; i++) {
    b.step();
    yield b.place;
  }
}

Iterable<Int32x4> counting() sync* {
  var c = Int32x4(0, 1, 2, 3);
  while (c.x < 12) {
    yield c;
    c += Int32x4(4, 4, 4, 4);
  }
}

Future<void> suspended() async {
  final b = Body.moving();
  await for (final p in placesOf(b)) {
    print(of(p));
  }
  print(counting().map(ofInts).join(', '));
  final sent = await Isolate.run(() {
    b.step();
    return b;
  });
  print('${of(sent.place)} | ${of(b.place)} ${sent.steps} ${b.steps}');
}

/// Makes garbage between the reads and writes of many bodies.
void collected() {
  final bodies = [
    for (var i = 0; i < 3000; i++)
      Body(Float32x4.splat(i.toDouble()), Int32x4(i, i, i, i)),
  ];
  final kept = <Object>[];
  for (var r = 0; r < 20; r++) {
    for (final b in bodies) {
      b.step();
      if (b.marks.x % 500 == r) kept.add(b.place);
    }
  }
  var sum = Float32x4.zero();
  for (final b in bodies) {
    sum += b.place;
  }
  print('${of(sum)} ${kept.length} ${of(kept.last as Float32x4)}');
}

void main() async {
  fields();
  variables();
  closures();
  identities();
  everywhere();
  searched();
  await suspended();
  collected();
}

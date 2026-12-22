// Records are the values of their fields. One that becomes an Object keeps
// its shape, its equality and its text.
typedef Point = ({int x, int y});

class Holder(this.held, final (double, Object) both) {
  (int, String)? held;
}

class const Eq(final int n) {
  @override
  bool operator ==(Object other) => other is Eq && other.n == n;
  @override
  int get hashCode => n;
  @override
  String toString() => 'Eq$n';
}

Object general(int n) => n == 0
    ? (1, name: 'zero')
    : n == 1
    ? (1, 2.5)
    : n == 2
    ? ()
    : 'text';
Point move(Point p, {Point by = (x: 1, y: 2)}) =>
    (x: p.x + by.x, y: p.y + by.y);
(int, String)? find(int n) => n > 0 ? (n, 'n$n') : null;
(num, Object) wide(int n) => (n, n + 0.5);
Object? nested(int n) => (n, (n + 1, 'in'), null);
String describe(Object? value) => switch (value) {
  (int a, name: String b) => 'int $a named $b',
  (int a, double b) => 'int $a double $b',
  () => 'empty',
  (_, (int b, _), var c) => 'nested $b $c',
  (var a, var b) => 'pair $a $b',
  _ => 'other $value',
};
void main(List<String> args) {
  final n = args.length;
  for (var i = 0; i < 4; i++) {
    print('${general(i)} ${describe(general(i))}');
  }
  print(move((x: n, y: 1)));
  print(move((x: n, y: 1), by: (x: 5, y: n)).y);
  final a = (n, 'n$n'), b = (n, 'n$n');
  print(
    '${a == b} ${a == (n, 'x')} ${(n, 1) == (n + 0.0, 1)} ${a == find(n)} ${find(0) == null} ${find(1)}',
  );
  print(
    '${general(0) == general(0)} ${general(0) == general(1)} ${general(2) == ()} ${(1, 2.5) == general(1)} ${(Eq(n), 1) == (Eq(n), 1)} ${(Eq(n), 1)}',
  );
  final w = wide(n);
  print('${w is (int, double)} ${w is (double, double)} ${w.$2}');
  if (w is (int, double)) print(w.$1.isEven);
  final Object o = w;
  print(
    '${o is (int, double)} ${o is (int, int)} ${o is (num, num)} ${o is Record} ${o is (int, double)?} ${(o as (int, Object)).$2}',
  );
  print('${nested(n)} ${describe(nested(n))}');
  final h = Holder(find(n), (1.5, a));
  print('${h.held?.$2} ${h.both.$2 == b} ${h.held == null}');
  h.held = (9, 'nine');
  print(h.held);
  var p = (0, 1);
  for (var i = 0; i < 10; i++) {
    p = (p.$2, p.$1 + p.$2);
  }
  print(p);
  final list = [(1, 'a'), (n, 'b')];
  list.add((3, 'c'));
  print('${list[2].$2} ${list[1]} ${list.length}');
  (int, {String? s})? opt = n == 0 ? null : (4, s: null);
  print('$opt ${opt?.s} ${opt?.$1}');
  opt ??= (6, s: 'six');
  print(opt);
  var (x, (y, z: q)) = (n, (n + 1, z: n + 2));
  (x, y) = (y, x);
  print('$x $y $q');
  final f = n > 0 ? (1, 2) : 'none';
  print(f);
  const c = (1, name: ('c', 2.5));
  print('$c ${c.name.$1} ${identical(null, find(0))}');
  const pair = (a: 1, b: c), swapped = (b: c, a: 1);
  const compared = [
    identical(pair, swapped),
    identical(pair, (a: 1.0, b: c)),
    (1, ('c', 2)) == (1, ('c', 2)),
    (1, 2) == (2, 1),
  ];
  print(compared);
  final (Object, Object) up = (n, 'up');
  print('${up.$1 == n} $up');
}

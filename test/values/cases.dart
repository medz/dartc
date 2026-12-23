// Cascades, dot shorthands, switches, patterns and their guards. A getter of a
// matched object runs once however many cases read it.
class P() {
  int x = 0, y = 0;
  P? next;
  int hits = 0;
  void add(int n) {
    hits += n;
  }

  int get sum => x + y;
}

P? none(int n) => n > 2 ? P() : null;

enum Color() {
  red,
  green,
  blue,
  cyan;

  static Color pick(int n) => n == 0 ? .red : .blue;
}

int color(Color c) {
  switch (c) {
    case .red:
      return 1;
    case Color.green:
      return 2;
    case Color.blue:
    case Color.cyan:
      return 3;
  }
}

int number(int n) {
  var r = 0;
  switch (n) {
    case 1:
      r = 10;
    case 2 || 3:
      r = 20;
    case 7:
      return 70;
    case 100:
      r = 5;
      break;
    default:
      r = -1;
  }
  return r;
}

int jump(int n) {
  var r = 0;
  switch (n) {
    one:
    case 1:
      r += 1;
      if (r > 5) break;
      continue two;
    two:
    case 2:
      r += 2;
      continue one;
    case 3:
      r = 100;
      continue three;
    three:
    default:
      r += 7;
  }
  return r;
}

String word(String s) => switch (s) {
  'a' || 'b' => 'ab',
  'c' => 'c',
  _ when s.length > 2 => 'long $s',
  _ => 'other',
};

sealed class Shape();

class Square(final int side) extends Shape;

class Circle(final int r) extends Shape;

class Pair(final Shape a, final Shape b) extends Shape;

int area(Shape s) => switch (s) {
  Square(:final side) => side * side,
  Circle(r: 0) => 0,
  Circle(:var r) => 3 * r * r,
  Pair(a: Square(side: 1), :final b) => 1000 + area(b),
  Pair(:final a, :final b) => area(a) + area(b),
};
var log = 0;

class G() {
  int get v {
    log = log * 10 + 1;
    return log;
  }
}

void once(G g) {
  switch (g) {
    case G(v: 5):
      print('five');
    case G(v: < 0):
      print('neg');
    case G(:final v) when v > 1000:
      print('big');
    case G(:final v):
      print('v $v $log');
  }
}

int nullable(int? n) {
  if (n case final m?) return m + 1;
  return -1;
}

int guarded(int n, int m) {
  var k = 0;
  final r = switch (n) {
    1 when (k = 5) > m => 1,
    > 0 && < 10 when k == 5 => 2,
    int x when x == k => 3,
    _ => 4,
  };
  return r * 100 + k;
}

/// The closure in the guard keeps the variable of its case, not the one that
/// the body assigns.
String kept(List<String> l) {
  var kept = () => '';
  bool keep(String Function() f) {
    kept = f;
    return true;
  }

  switch (l) {
    case [var a, _] when keep(() => a):
    case [var a] when keep(() => a):
      a = 'after';
      return '${kept()} $a';
  }
  return '';
}

(int, String) both(int n) => (n + 1, 'n$n');
void main(List<String> args) {
  final n = args.length + 3;
  final p = P()
    ..x = n
    ..y = 4
    ..add(1)
    ..add(2)
    ..next = (P()..x = 9);
  print('${p.sum} ${p.hits} ${p.next!.x}');
  final q = none(n)
    ?..x = 7
    ..add(5);
  print(q?.hits);
  print(
    none(0)
      ?..x = 7
      ..add(5),
  );
  final l = [1, 2, 3]
    ..[0] = n
    ..add(8);
  print('${l[0]} ${l.length}');
  print(
    '${color(Color.red)} ${color(Color.green)} ${color(.blue)} ${color(Color.cyan)} ${color(Color.pick(n))}',
  );
  print(
    '${number(1)} ${number(2)} ${number(3)} ${number(7)} ${number(100)} ${number(4)} ${number(-3)}',
  );
  print('${jump(1)} ${jump(2)} ${jump(3)} ${jump(4)}');
  print('${word('a')} ${word('b')} ${word('c')} ${word('dddd')} ${word('d')}');
  print(
    '${area(Square(n))} ${area(Circle(2))} ${area(Circle(0))} ${area(Pair(Square(1), Circle(1)))} ${area(Pair(Square(2), Circle(1)))}',
  );
  once(G());
  print('${nullable(null)} ${nullable(4)}');
  print('${guarded(1, 4)} ${guarded(1, 5)} ${guarded(0, 9)} ${guarded(20, 9)}');
  var (a, b) = both(n);
  print('$a $b');
  var c = 1, d = 2;
  (c, d) = (d, c + d);
  print('$c $d');
  final (x: int xx, :y) = (x: n, y: 2.5);
  print('$xx $y');
  if ((c, d) case (1, _) || (_, 3)) print('hit');
  switch ((n, c)) {
    case (1, final z) || (3, final z):
      print('z $z');
    case (final z, 2):
      print('w $z');
  }
  final [f, _, ..., g] = l;
  print('$f $g');
  if (l case [_, 2, ...]) print('two');
  Object o = n;
  switch (o) {
    case String s:
      print('s $s');
    case int i when i > 100:
      print('?');
    case int i:
      print('i $i');
  }
  for (var (i, j) = (0, 1); i < 20; (i, j) = (j, i + j)) {
    print(i);
  }
  print(log);
  print(kept(['before']));
}

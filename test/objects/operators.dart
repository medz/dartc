// An operator is a member: it can be inherited, called on super, generic and
// called on dynamic.

class V {
  final double x, y;
  V(this.x, this.y);
  V operator +(V o) => V(x + o.x, y + o.y);
  V operator -() => V(-x, -y);
  double operator [](int i) => i == 0 ? x : y;
  bool operator <(V o) => x < o.x;
  @override
  bool operator ==(Object other) => other is V && other.x == x && other.y == y;
  @override
  int get hashCode => 7;
  @override
  String toString() => 'V($x, $y)';
}

class Grid<T> {
  T a, b;
  Grid(this.a, this.b);
  T operator [](int i) => i == 0 ? a : b;
  void operator []=(int i, T v) {
    if (i == 0) {
      a = v;
    } else {
      b = v;
    }
  }

  int operator ~() => 9;
}

class Sub extends V {
  final int tag;
  Sub(super.x, super.y, this.tag);
  @override
  V operator +(V o) => super + o;
  @override
  bool operator ==(Object o) => o is Sub && super == o && tag == o.tag;
  @override
  double operator [](int i) => super[i] * 10;
  @override
  int get hashCode => super.hashCode + 1;
  @override
  String toString() => '${super.toString()}#$tag';
}

class Plain {
  @override
  String toString() => super.toString();
}

class D1 {
  dynamic operator [](Object? k) => k;
}

void main() {
  final a = V(1.0, 2.0), b = V(3.0, 4.0);
  print(a + b);
  print(-a);
  print(a[1]);
  print(a < b);
  print(a == V(1.0, 2.0));
  print(a == b);
  print(a != b);
  print(a.hashCode);
  final g = Grid<int>(1, 2);
  g[0] = 5;
  g[1] += g[0];
  g[0]++;
  print(g[0]);
  print(g[1]);
  print(~g);
  Grid<num> h = g;
  h[1] = 3;
  print(h[1]);
  try {
    h[0] = 1.5;
  } on TypeError {
    print('no');
  }
  final s = Sub(1.0, 2.0, 3);
  print(s + a);
  print(s == Sub(1.0, 2.0, 3));
  print(s == Sub(1.0, 2.0, 4));
  print(s[0]);
  print(s.hashCode);
  print(s);
  V? n;
  print(n == a);
  print(n == null);
  print(a == n);
  Object? o = a;
  print(o == V(1.0, 2.0));
  print(a == o);
  print(Plain());
  var v = a;
  v += b;
  print(v);
  print(D1()['k']);
  print(Plain() == Plain());
  dynamic d = a;
  print(d + b);
  print(d[0]);
  print(d < b);
  print(-d);
}

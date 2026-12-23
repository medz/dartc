// The initializers of the class run before those of its superclass, and the
// body of the superclass before its own.
// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)

int log(int n) {
  print('init $n');
  return n;
}

class Base {
  final int a = log(1);
  final int b;
  int c = log(2), d;
  Base(this.b, {int extra = 7}) : d = log(3) + extra {
    print('base body $a $b $c $d');
  }
  Base.named(int x) : this(log(x) * 2, extra: log(5));
}

class Derived extends Base {
  final int e = log(10);
  final int f;
  Derived(super.b, int q, {super.extra}) : f = log(q) {
    print('derived body $e $f $b');
    q++;
    print(q);
  }
  Derived.other(int q) : f = q + 1, super.named(log(20)) {
    if (q > 5) return;
    print('small');
  }
  factory Derived.make(int n) {
    print('factory');
    return n > 3 ? Derived(n, n + 1, extra: 1) : Derived.other(n);
  }
  factory Derived.redirect(int n, {int extra}) = More.again;
}

class More extends Derived {
  More(int n) : super(n, n);
  More.again(int n, {int extra = 40}) : super(n, extra);
}

class Node {
  final int v;
  final Node? next;
  Node(this.v, [this.next]);
  int sum() => v + (next?.sum() ?? 0);
}

class Cap {
  int total = 0;
  Cap(int n) {
    void add(int k) {
      n += k;
    }

    add(1);
    add(2);
    print('$n');
  }
}

class P(final int x, int y) {
  final int z = y * 2;
  this : assert(true);
  int get s => x + z;
}

void main(List<String> args) {
  Derived(3, 4);
  print('--');
  Derived.other(9);
  print('--');
  Derived.make(5);
  Derived.make(1);
  print('--');
  Derived.redirect(8);
  print('--');
  More(2);
  print(Node(1, Node(2, Node(args.length))).sum());
  Cap(5);
}

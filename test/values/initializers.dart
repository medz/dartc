class Cell(final int n) {
  int read() => n;
}

class Twin(super.n) extends Cell {
  @override
  int read() => n * 2;
}

int call(int Function() f) => f();
int check(int n) => n > 0 ? n : throw n;

// The initializers run in order, then the superconstructor, then the body.
// Each reads what the ones before it assigned to a parameter.
// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)
class Parts extends Cell {
  final int first, last;

  new written(Cell x)
    : first = (x = Twin(x.n + 3)).n,
      last = x.read(),
      super((x = Twin(x.n + 1)).read() * 10 + x.read());

  new chosen(int x, bool write)
    : first = write ? (x = 5) : 1,
      last = x,
      super(x + 1);

  new captured(Cell x)
    : first = call(() => (x = Twin(x.n + 1)).read()),
      last = x.read(),
      super(call(() => x.read() + 1)) {
    print(call(() => x.read()));
  }
}

// x is the parameter in the initializer list and the field in the body.
class Declared(var Cell x) {
  final int seen;
  this : seen = call(() => x.read()) {
    x = Twin(9);
  }
}

// The rest of a constructor can throw when its own body cannot.
class Checked(int x) {
  final int n = check(x);
  this {
    x++;
  }
}

class Failing() {
  this {
    check(0);
  }
}

class Implied(int x) extends Failing {
  this {
    x++;
  }
}

void show(Parts p) {
  print(p.first);
  print(p.last);
  print(p.n);
}

/// A loop in an initializer changes its variable as one in a body does.
final class Rows() {
  final squares = [for (var i = 0; i < 4; i++) i * i];
}

final odd = [for (var i = 1; i < 6; i += 2) i];

/// A null-aware element adds what it has and what follows it comes after.
/// [Constants](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.8/null-aware-elements/feature-specification.md#L489-L492)
const int? none = null, two = 2, seven = 7;
const some = [?two, ?none, 3];
const pairs = {?two: 5, ?none: 6, 4: ?none, 5: ?seven};

void main(List<String> args) {
  print(some.last + some.length);
  print(pairs[5]! + pairs.length);
  print(Rows().squares.last);
  print(odd.last);
  final n = args.length;
  show(Parts.written(Cell(n)));
  show(Parts.chosen(7, n > 0));
  show(Parts.captured(Cell(n)));
  final declared = Declared(Cell(n));
  print(declared.seen);
  print(declared.x.read());
  try {
    print(Checked(n).n);
    Implied(n);
  } on int catch (e) {
    print(e - 1);
  }
}

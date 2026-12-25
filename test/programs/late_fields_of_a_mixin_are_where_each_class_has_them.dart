// The fields of a superclass come before those of a mixin, so the late fields
// of one mixin are at another place in each class that applies it.
class Base(final int id);

class Wide(super.id) extends Base {
  String first = 'wide';
  double second = 2.5;
}

mixin Late on Base {
  late final text = 'text $id';
  late int number = id * 10;
  late String given;
  late final (int, String) once;
  late final int Function(int) add = (n) => n + id;

  String show() {
    number += 1;
    given = 'given $id';
    once = (id, 'once');
    return '$text, $number, $given, $once, ${add(5)}';
  }
}

class Narrow(super.id) extends Base with Late;
class Broad(super.id) extends Wide with Late;

class Below(super.id) extends Broad {
  String last = 'last';
}

mixin Upper on Late {
  late final upper = 'upper $text $number';
  late double half = id / 2;
}

class NarrowUpper(super.id) extends Narrow with Upper;
class BroadUpper(super.id) extends Broad with Upper;
class Both(super.id) extends Base with Late, Upper;

mixin Items<T> on Base {
  late final List<T> items = [];
  late T last;
  late final T only;

  String put(T value) {
    items.add(value);
    last = value;
    only = value;
    try {
      only = value;
    } on Error {
      return '$items $last $only';
    }
    return 'written twice';
  }
}

class Ints(super.id) extends Base with Items<int>;
class Doubles(super.id) extends Wide with Items<double>;
class Any<T>(super.id) extends Wide with Items<T>;

mixin class Named {
  late final String name = 'named $kind';
  late int count;

  String get kind => 'alone';
}

class Mixed(super.id) extends Wide with Named {
  @override
  String get kind => 'mixed';
}

mixin Counts {
  late int count = 0;

  int next() => ++count;
}

class Once with Counts {
  String between = 'between';
}

class Twice extends Once with Counts {
  int both() => next() * 10 + super.next();
}

mixin Fails on Base {
  late final int value = int.parse('no $id');
}

class NarrowFails(super.id) extends Base with Fails;
class BroadFails(super.id) extends Wide with Fails;

String put<T>(Items<T> items, T value) => items.put(value);

void main() {
  for (final Base one in [
    Narrow(1),
    Broad(2),
    Below(3),
    NarrowUpper(4),
    BroadUpper(5),
    Both(6),
  ]) {
    if (one is Late) print(one.show());
    if (one is Upper) print('${one.upper}, ${one.half += 1}');
    if (one is Wide) print('${one.first} ${one.second}');
    if (one is Below) print(one.last);
  }

  print(put(Ints(1), 7));
  print(put(Doubles(2), 0.5));
  print(put(Any<bool>(3), true));
  print(put(Any<String>(4), 'text'));

  for (final named in [Named(), Mixed(1)]) {
    try {
      print(named.count);
    } on Error {
      named.count = 3;
    }
    print('${named.name} ${named.count}');
  }

  final twice = Twice();
  print('${twice.both()} ${twice.both()} ${twice.between} ${Once().next()}');

  for (final Fails fails in [NarrowFails(1), BroadFails(2)]) {
    try {
      print(fails.value);
    } on FormatException catch (error) {
      print(error.source);
    }
  }

  final dynamic unknown = Broad(9);
  unknown.number = 4;
  print('${unknown.number} ${unknown.text} ${unknown.second}');
}

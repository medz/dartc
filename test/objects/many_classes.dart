// A call of a member that many classes have runs that of the class of the
// receiver.
// [Method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14570-L14580)

abstract class Shape {
  double scale(int by, [int extra = 0]);
  (int, String) describe<T>(T of);
  void grow(int by);
  int get size;
  set size(int value);
  Shape operator +(Shape other);
}

class S0<T> implements Shape {
  S0(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 0]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '0 $T $U $of');
  @override
  void grow(int by) => size += by + 0;
  @override
  Shape operator +(Shape other) => S1<T>(size + other.size);
}

class S1<T> implements Shape {
  S1(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 1]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '1 $T $U $of');
  @override
  void grow(int by) => size += by + 1;
  @override
  Shape operator +(Shape other) => S2<T>(size + other.size);
}

class S2<T> implements Shape {
  S2(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 2]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '2 $T $U $of');
  @override
  void grow(int by) => size += by + 2;
  @override
  Shape operator +(Shape other) => S3<T>(size + other.size);
}

class S3<T> implements Shape {
  S3(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 3]) {
    if (by > 3) throw StateError('3');
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '3 $T $U $of');
  @override
  void grow(int by) => size += by + 3;
  @override
  Shape operator +(Shape other) => S4<T>(size + other.size);
}

class S4<T> implements Shape {
  S4(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 4]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '4 $T $U $of');
  @override
  void grow(int by) => size += by + 4;
  @override
  Shape operator +(Shape other) => S5<T>(size + other.size);
}

class S5<T> implements Shape {
  S5(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 5]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '5 $T $U $of');
  @override
  void grow(int by) => size += by + 5;
  @override
  Shape operator +(Shape other) => S6<T>(size + other.size);
}

class S6<T> implements Shape {
  S6(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 6]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '6 $T $U $of');
  @override
  void grow(int by) => size += by + 6;
  @override
  Shape operator +(Shape other) => S7<T>(size + other.size);
}

class S7<T> implements Shape {
  S7(this.start);
  @override
  final int start;
  int get size => start * 2;
  set size(int v) => print("set $v");
  @override
  double scale(int by, [int extra = 7]) {
    if (by > 7) throw StateError('7');
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '7 $T $U $of');
  @override
  void grow(int by) => size += by + 7;
  @override
  Shape operator +(Shape other) => S8<T>(size + other.size);
}

class S8<T> implements Shape {
  S8(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 8]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '8 $T $U $of');
  @override
  void grow(int by) => size += by + 8;
  @override
  Shape operator +(Shape other) => S9<T>(size + other.size);
}

class S9<T> implements Shape {
  S9(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 9]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '9 $T $U $of');
  @override
  void grow(int by) => size += by + 9;
  @override
  Shape operator +(Shape other) => S10<T>(size + other.size);
}

class S10<T> implements Shape {
  S10(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 10]) {
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '10 $T $U $of');
  @override
  void grow(int by) => size += by + 10;
  @override
  Shape operator +(Shape other) => S11<T>(size + other.size);
}

class S11<T> implements Shape {
  S11(this.size);
  @override
  int size;
  @override
  double scale(int by, [int extra = 11]) {
    if (by > 11) throw StateError('11');
    return size * by + extra / 2;
  }

  @override
  (int, String) describe<U>(U of) => (size, '11 $T $U $of');
  @override
  void grow(int by) => size += by + 11;
  @override
  Shape operator +(Shape other) => S0<T>(size + other.size);
}

class Other {
  const Other();
}

void show(Shape s, Shape other) {
  s.grow(3);
  s.size += 1;
  print('${s.describe<num>(2)} ${s.describe('x').$2} ${(s + other).size}');
  try {
    print('${s.scale(9)} ${s.scale(2, 1)}');
  } on StateError catch (e) {
    print(e.message);
  }
}

void main() {
  final shapes = <Shape>[
    S0<String>(0 + 1),
    S1<int>(1 + 1),
    S2<String>(2 + 1),
    S3<int>(3 + 1),
    S4<String>(4 + 1),
    S5<int>(5 + 1),
    S6<String>(6 + 1),
    S7<int>(7 + 1),
    S8<String>(8 + 1),
    S9<int>(9 + 1),
    S10<String>(10 + 1),
    S11<int>(11 + 1),
    S3<bool>(40),
  ];
  for (final (i, s) in shapes.indexed) {
    show(s, shapes[(i * 5) % shapes.length]);
  }
  final List<Object> mixed = [...shapes, const Other(), 3];
  for (final dynamic o in mixed) {
    try {
      print(o.size);
      o.size = 'x';
    } on NoSuchMethodError {
      print('no size');
    } on TypeError {
      print('no int');
    }
  }
}

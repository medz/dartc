/// Tests methods, fields and type tests of classes that are declared before
/// the classes that they extend.
void main() {
  final boxes = [
    for (final a in [A(), B(), C(), D(), E()]) Box(a),
  ];
  for (final Box(:value) in boxes) {
    final size = value.size;
    print('${value.name} ${size()} ${value.count} ${value is B} ${value is D}');
  }
  for (final value in [E(), D(), C(), B()]) {
    print('${value.name} ${value is C} ${value is E}');
  }
}

final class Box(final A value);

class E extends D {
  @override
  String get name => 'E';
}

class D extends B {
  @override
  int size() => 4;

  @override
  int get count => 40;
}

class C extends B {
  @override
  String get name => 'C';
}

class B extends A {
  @override
  String get name => 'B';

  @override
  final int count = 20;
}

class A {
  String get name => 'A';
  int get count => 10;
  int size() => 1;
}

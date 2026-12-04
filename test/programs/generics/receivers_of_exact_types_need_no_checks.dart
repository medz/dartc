// Objects that a literal or a generative constructor made have exactly the
// type arguments of their static type; others may have narrower ones.
class Box<T> {
  T? value;
  void put(T given) => value = given;
}

class Narrow<T extends num> extends Box<T> {
  Narrow();
  factory Narrow.ints() => _Ints() as Narrow<T>;
}

class _Ints extends Narrow<int> {}

void main() {
  final numbers = <num>[1];
  numbers.add(1.5);
  print(numbers); // expect: [1, 1.5]
  final List<num> wider = <int>[1];
  try {
    wider.add(1.5);
  } on TypeError {
    print('wider: refused');
  }
  // expect: wider: refused
  final box = Box<num>();
  box.put(2.5);
  print(box.value); // expect: 2.5
  final Box<num> made = Narrow<int>();
  try {
    made.put(2.5);
  } on TypeError {
    print('made: refused');
  }
  // expect: made: refused
  final Narrow<num> factory = Narrow.ints();
  try {
    factory.put(2.5);
  } on TypeError {
    print('factory: refused');
  }
  // expect: factory: refused
  final copy = numbers;
  copy.add(3);
  print(copy); // expect: [1, 1.5, 3]
  Box<num>().put(4.5);
  <num>{}.add(5.5);
  print('literals'); // expect: literals
}

class Box<T> {
  final T value;
  Box(this.value);
}

class IntBox extends Box<int> {
  IntBox(super.value);
}

void main() {
  Object box = Box<int>(1);
  print(box is Box<num>); // expect: true
  print(box is Box<String>); // expect: false
  print(box is Box<int?>); // expect: true
  print(IntBox(2) is Box<num>); // expect: true
  print(<int>[1] is List<num>); // expect: true
  print(<int>[1] is Iterable<String>); // expect: false
}

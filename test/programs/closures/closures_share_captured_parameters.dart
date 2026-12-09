int Function(int) adjust(int value, bool up) {
  final advance = (int by) => value += by;
  final rewind = (int by) => value -= by;
  (up ? advance : rewind)(3);
  value++;
  final result = advance;
  return result;
}

int scaled({required int value, int scale = 4}) => value * scale;

void main() {
  final a = adjust(8, true), b = adjust(8, false);
  print(a(2)); // expect: 14
  print(b(2)); // expect: 8
  print(a(1)); // expect: 15
  print(Function.apply(scaled, null, {#value: 3}) as int); // expect: 12
  try {
    Function.apply(scaled, null);
  } on NoSuchMethodError {
    print(7);
  }
  // expect: 7
}

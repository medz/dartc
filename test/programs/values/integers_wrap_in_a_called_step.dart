// The sum wraps as 64-bit two's complement before the branch tests it.
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

int callStep(int x, int y) => step(x, y);

void main() {
  const max = 9223372036854775807, min = -max - 1;
  print(callStep(3, 4)); // expect: 7
  print(callStep(-6, 2)); // expect: 2
  print(callStep(-2, 2)); // expect: 0
  print(callStep(0, 0)); // expect: 0
  print(callStep(max, 0)); // expect: 9223372036854775807
  print(callStep(min, 0)); // expect: 0
  print(callStep(max, 1)); // expect: 1
  print(callStep(min, -1)); // expect: 9223372036854775807
}

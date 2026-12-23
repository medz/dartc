// A test before a division can show its operand's sign. Every function gives
// the same results where the test shows nothing.
int positive(int n) => n > 0 ? n ~/ 3 * 1000 + n % 5 : -1;
int belowMinusOne(int n) => -2 < n ? n ~/ 3 * 1000 + n % 5 : -1;
int otherwise(int n) => n < 0 ? n ~/ 3 * 1000 + n % 5 : n ~/ 3 - n % 5;
int negative(int n) => n < -1 ? 7 : n ~/ 3 * 1000 + n % 5;

// The test does not hold after the statement that it guards.
int after(int n) {
  var seen = 0;
  if (n > 5) seen = n ~/ 3;
  return seen + n ~/ 3 * 1000 + n % 5;
}

// Both arms compute a value for the next iteration.
int halve(int n) {
  var steps = 0;
  while (n > 1) {
    n = n % 2 == 0 ? n ~/ 2 : 3 * n + 1;
    steps++;
  }
  return steps;
}

int drift(int n, int count) {
  while (count > 0) {
    n = n % 4 == 1 ? n + 1 : n * 5 - 3;
    count--;
  }
  return n;
}

int climb(int n, int count) {
  while (count > 0) {
    n = n < count ? n ~/ 2 : n + 1;
    count--;
  }
  return n;
}

// A comparison with zero needs no more of a remainder than whether it is one.
int multiple(int n) =>
    (n % 3 == 0 ? 1 : 0) + (n % 9 != 0 ? 2 : 0) + (0 == n % 7 ? 4 : 0);

int rest(int n, int divisor) => n % divisor;
int quotient(int n, int divisor) => n ~/ divisor;

void main(List<String> arguments) {
  final n = int.parse(arguments[0]);
  print(positive(n));
  print(belowMinusOne(n));
  print(otherwise(n));
  print(negative(n));
  print(after(n));
  print(drift(n, 40));
  print(climb(n, 9));
  print(halve(n));
  print(multiple(n));
  final divisors = [-7, 1 << 63];
  print(divisors.map((d) => '${rest(n, d)},${quotient(n, d)}').join(','));
}

// A call through a table of functions passes what no register takes below
// everything that the caller keeps in its frame.
abstract class Digits {
  int of(int a, int b, int c, int d, int e, int f, int g, int h, int i, int j);
}

class D0 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => a - j;
}

class D1 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => b - i;
}

class D2 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => c - h;
}

class D3 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => d - g;
}

class D4 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => e - f;
}

class D5 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => a * j;
}

class D6 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => b * i;
}

class D7 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => c * h;
}

class D8 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => d * g;
}

class D9 implements Digits {
  @override
  int of(a, b, c, d, e, f, g, h, i, j) => e * f;
}

int both(List<int> n, Digits digits, int times) {
  final [a, b, c, d, e, f, g, h, i, j] = n;
  final up = digits.of(a, b, c, d, e, f, g, h, i, j);
  final down = digits.of(j, i, h, g, f, e, d, c, b, a);
  final rest = times == 0 ? 0 : both(n, digits, times - 1);
  return rest + up - 3 * down + a + b + c + d + e + f + g + h + i + j;
}

void main() {
  final n = [for (var i = 1; i <= 10; i++) i * i];
  final all = [D0(), D1(), D2(), D3(), D4(), D5(), D6(), D7(), D8(), D9()];
  for (final digits in all) {
    print(both(n, digits, 1));
  }
}

// A function that names an operation of the machine gives what its body gives.
@pragma('dartc:machine', 'multiplyHigh')
int high(int a, int b) => highInDart(a, b);

int highInDart(int a, int b) {
  final x = a & 0xffffffff, y = a >>> 32, u = b & 0xffffffff, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & 0xffffffff);
  return y * v + (middle >>> 32) + (other >>> 32);
}

@pragma('dartc:machine', 'carryOf')
int carry(int sum, int term) => carryInDart(sum, term);

int carryInDart(int sum, int term) => sum ^ 1 << 63 < term ^ 1 << 63 ? 1 : 0;

// Names that mean nothing here, and functions unlike the operation, are what
// their bodies say.
@pragma('dartc:machine', 'noSuchOperation')
int unknown(int a, int b) => a - b;

@pragma('dartc:machine')
int unnamed(int a, int b) => a - b;

@pragma('dartc:machine', 'multiplyHigh')
int single(int a) => a + 1;

@pragma('dartc:machine', 'multiplyHigh')
int? orNull(int? a, int? b) => a ?? b;

@pragma('dartc:machine', 'multiplyHigh')
int optional(int a, [int b = 3]) => a + b;

@pragma('dartc:machine', 'carryOf')
double other(double a, double b) => a / b;

extension on int {
  @pragma('dartc:machine', 'multiplyHigh')
  int plus(int a, int b) => this + a + b;
}

abstract final class Words {
  @pragma('dartc:machine', 'multiplyHigh')
  static int high(int a, int b) => highInDart(a, b);
}

void main() {
  final words = [
    for (final n in [0, 1, 2, 19, 1 << 31, 1 << 32, 1 << 51, 1 << 63]) ...[
      n - 1,
      n,
      n + 1,
      -n,
      ~(n >>> 1),
    ],
  ];
  // The numbers of SplitMix64.
  for (var i = 1, state = 0; i <= 60; i++) {
    state += 0x9e3779b97f4a7c15;
    var z = (state ^ state >>> 30) * 0xbf58476d1ce4e5b9;
    z = (z ^ z >>> 27) * 0x94d049bb133111eb;
    words.add((z ^ z >>> 31) >>> i % 3 * 21);
  }
  var unlike = 0, sum = 0;
  for (final a in words) {
    for (final b in words) {
      final low = a * b, total = a + b;
      if (high(a, b) != highInDart(a, b)) unlike++;
      if (Words.high(a, b) != high(b, a)) unlike++;
      if (carry(a, b) != carryInDart(a, b)) unlike++;
      if (carry(total, a) != carryInDart(total, a)) unlike++;
      // Both halves of a product, and a sum of two words.
      final upper = high(a, b) + a + carry(low + b, b);
      if (upper != highInDart(a, b) + a + carryInDart(low + b, b)) unlike++;
      sum = sum * 31 + upper;
    }
  }
  print('${words.length} words, $unlike unlike, $sum');
  final use = [high, carry];
  print([for (final f in use) f(-1, -2)]);
  print([
    unknown(5, 7),
    unnamed(5, 7),
    single(4),
    orNull(null, 6),
    optional(4),
  ]);
  print([other(1, 4), 1.plus(2, 3)]);
}

// Division by constants gives what dividing gives, for the dividends at
// the edges and around multiples.
int mix(int sum, int value) => (sum * 31 + value) & 0xffffffffffff;

final dividends = [
  0,
  1,
  -1,
  2,
  -2,
  9,
  -9,
  10,
  -10,
  11,
  -11,
  99,
  -99,
  641,
  -641,
  7918,
  7919,
  -7919,
  1 << 31,
  -(1 << 31),
  1 << 32,
  (1 << 32) + 1,
  1 << 62,
  -(1 << 62),
  0x7fffffffffffffff,
  -0x7fffffffffffffff - 1,
  -0x7fffffffffffffff,
  0x123456789abcdef,
  -0x123456789abcdef,
  1000000007 * 3,
  -1000000006,
];

void main() {
  var sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 2);
    sum = mix(sum, x % 2);
    sum = mix(sum, x.remainder(2));
  }
  print(sum); // expect: 238846203389008
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 3);
    sum = mix(sum, x % 3);
    sum = mix(sum, x.remainder(3));
  }
  print(sum); // expect: 255966955935208
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 5);
    sum = mix(sum, x % 5);
    sum = mix(sum, x.remainder(5));
  }
  print(sum); // expect: 84117869940771
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 7);
    sum = mix(sum, x % 7);
    sum = mix(sum, x.remainder(7));
  }
  print(sum); // expect: 129763259366889
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 10);
    sum = mix(sum, x % 10);
    sum = mix(sum, x.remainder(10));
  }
  print(sum); // expect: 175167510859771
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 16);
    sum = mix(sum, x % 16);
    sum = mix(sum, x.remainder(16));
  }
  print(sum); // expect: 171683966279589
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 100);
    sum = mix(sum, x % 100);
    sum = mix(sum, x.remainder(100));
  }
  print(sum); // expect: 166191565412679
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 641);
    sum = mix(sum, x % 641);
    sum = mix(sum, x.remainder(641));
  }
  print(sum); // expect: 273780978911092
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 7919);
    sum = mix(sum, x % 7919);
    sum = mix(sum, x.remainder(7919));
  }
  print(sum); // expect: 86576176090728
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 100003);
    sum = mix(sum, x % 100003);
    sum = mix(sum, x.remainder(100003));
  }
  print(sum); // expect: 76664038926414
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 1000000007);
    sum = mix(sum, x % 1000000007);
    sum = mix(sum, x.remainder(1000000007));
  }
  print(sum); // expect: 37546053564207
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 4294967296);
    sum = mix(sum, x % 4294967296);
    sum = mix(sum, x.remainder(4294967296));
  }
  print(sum); // expect: 149533356481458
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 0x4000000000000001);
    sum = mix(sum, x % 0x4000000000000001);
    sum = mix(sum, x.remainder(0x4000000000000001));
  }
  print(sum); // expect: 75406447257019
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 0x4000000000000000);
    sum = mix(sum, x % 0x4000000000000000);
    sum = mix(sum, x.remainder(0x4000000000000000));
  }
  print(sum); // expect: 10595152204388
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 0x7fffffffffffffff);
    sum = mix(sum, x % 0x7fffffffffffffff);
    sum = mix(sum, x.remainder(0x7fffffffffffffff));
  }
  print(sum); // expect: 192838703974694
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -2);
    sum = mix(sum, x % -2);
    sum = mix(sum, x.remainder(-2));
  }
  print(sum); // expect: 220600027789336
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -3);
    sum = mix(sum, x % -3);
    sum = mix(sum, x.remainder(-3));
  }
  print(sum); // expect: 149442715414150
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -7);
    sum = mix(sum, x % -7);
    sum = mix(sum, x.remainder(-7));
  }
  print(sum); // expect: 197636315174545
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -10);
    sum = mix(sum, x % -10);
    sum = mix(sum, x.remainder(-10));
  }
  print(sum); // expect: 155566610574241
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -16);
    sum = mix(sum, x % -16);
    sum = mix(sum, x.remainder(-16));
  }
  print(sum); // expect: 180026447816251
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -1000000007);
    sum = mix(sum, x % -1000000007);
    sum = mix(sum, x.remainder(-1000000007));
  }
  print(sum); // expect: 65656431555901
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -0x4000000000000000);
    sum = mix(sum, x % -0x4000000000000000);
    sum = mix(sum, x.remainder(-0x4000000000000000));
  }
  print(sum); // expect: 66546533007516
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ -0x7fffffffffffffff);
    sum = mix(sum, x % -0x7fffffffffffffff);
    sum = mix(sum, x.remainder(-0x7fffffffffffffff));
  }
  print(sum); // expect: 156752987010788
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 6);
    sum = mix(sum, x % 6);
    sum = mix(sum, x.remainder(6));
  }
  print(sum); // expect: 109585945264266
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 9);
    sum = mix(sum, x % 9);
    sum = mix(sum, x.remainder(9));
  }
  print(sum); // expect: 75932894497229
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 25);
    sum = mix(sum, x % 25);
    sum = mix(sum, x.remainder(25));
  }
  print(sum); // expect: 73174352265082
  sum = 0;
  for (final x in dividends) {
    sum = mix(sum, x ~/ 12345678901);
    sum = mix(sum, x % 12345678901);
    sum = mix(sum, x.remainder(12345678901));
  }
  print(sum); // expect: 43945357086933
}

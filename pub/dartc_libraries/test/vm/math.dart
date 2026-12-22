import 'package:dartc_libraries/math/math.dart';
import 'package:test/test.dart';

void _checkLimits() {
  expect(min(1, 2.5), 1);
  expect(max(1, 2.5), 2.5);
  expect(min(0.0, -0.0).isNegative && min(-0.0, 0.0).isNegative, isTrue);
  expect(max(0.0, -0.0).isNegative || max(-0.0, 0.0).isNegative, isFalse);
  expect(min(0, -0.0).isNegative, isTrue);
  for (final function in [min<num>, max<num>]) {
    expect(function(double.nan, 1).isNaN, isTrue);
    expect(function(1, double.nan).isNaN, isTrue);
  }
}

void _checkPower() {
  expect(pow(3, 4), 81);
  expect(pow(2, 64), 0);
  expect(pow(-3, 41), isA<int>());
  expect(pow(0, 0), 1);
  expect(pow(2, -1), 0.5);
  expect(pow(2.0, 3), isA<double>());
}

void _checkRandom() {
  final a = Random(7), b = Random(7), secure = Random.secure();
  for (final max in [1, 2, 3, 100, (1 << 31) + 1, 1 << 32]) {
    for (var i = 0; i < 1000; i++) {
      final value = a.nextInt(max);
      expect(value, b.nextInt(max));
      expect(value, inInclusiveRange(0, max - 1));
      expect(secure.nextInt(max), inInclusiveRange(0, max - 1));
    }
  }
  final counts = List.filled(6, 0);
  var sum = 0.0, trues = 0;
  for (var i = 0; i < 60000; i++) {
    counts[a.nextInt(6)]++;
    final value = a.nextDouble();
    expect(value >= 0 && value < 1, isTrue);
    sum += value;
    if (a.nextBool()) trues++;
  }
  // Each bound is more than six standard deviations away.
  expect(counts, everyElement(inInclusiveRange(9400, 10600)));
  expect(sum / 60000, closeTo(0.5, 0.01));
  expect(trues, inInclusiveRange(29200, 30800));
  expect(Random().nextInt(1 << 32) == Random().nextInt(1 << 32), isFalse);
  for (final max in [0, -1, (1 << 32) + 1]) {
    expect(() => a.nextInt(max), throwsRangeError);
  }
}

void _checkShapes() {
  expect(const Point(10, 100) + const Point(10, 10), const Point(20, 110));
  expect(const Point(-10, -20) - const Point(100, 100), Point(-110, -120));
  expect(const Point(10, 100) * 10, const Point(100, 1000));
  expect(() => const Point(10, 100) * 1.5, throwsA(isA<TypeError>()));
  expect(const Point(3, 4).magnitude, 5.0);
  expect(const Point(-10, 0).squaredDistanceTo(const Point(100, 0)), 12100);

  final corner = Rectangle.fromPoints(const Point(300, 50), Point(20, 600));
  expect('$corner', 'Rectangle (20, 50) 280 x 550');
  expect((corner.right, corner.bottom), (300, 600));
  expect(const Rectangle(1, 2, -3, 4).width, 0);
  expect(const Rectangle(0.0, 0.0, -1.0, 1.0).width, 0.0);
  const a = Rectangle(0, 0, 10, 10), b = Rectangle(5, 6, 10, 10);
  expect(a.intersection(b), const Rectangle(5, 6, 5, 4));
  expect(a.intersection(const Rectangle(11, 0, 1, 1)), isNull);
  expect(a.intersects(const Rectangle(10, 10, 1, 1)), isTrue);
  expect(a.boundingBox(b), const Rectangle(0, 0, 15, 16));
  expect(a.containsRectangle(b) || !a.containsPoint(b.topLeft), isFalse);
  final moving = MutableRectangle(20, 50, 300, 600)
    ..left = 0
    ..width = -5;
  expect(moving, const Rectangle(0, 50, 0, 600));
  expect(moving.hashCode, const Rectangle(0, 50, 0, 600).hashCode);
}

void main() {
  test('min and max order zeros and pass on NaN', _checkLimits);
  test('an integer power is an int', _checkPower);
  test('random numbers keep their bounds', _checkRandom);
  test('points and rectangles', _checkShapes);
}

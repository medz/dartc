import 'dart:typed_data';

void main() {
  var x = Float32x4(0.25, 0.5, 0.75, 1);
  final a = Float32x4(0.5, 0.75, 0.25, 0.125), b = Float32x4(1, 2, 3, 4);
  var y = Float64x2(1.5, -2.5);
  final c = Float64x2(0.75, 0.5), d = Float64x2(0.25, -0.5);
  var z = Int32x4(1, 2, 3, 4);
  final step = Int32x4(17, -31, 43, -73);
  for (var i = 0; i < 180000; i++) {
    x = x * a + b;
    y = y * c + d;
    z = z + step;
  }
  print(x.x + x.y + x.z + x.w + y.x + y.y + z.x + z.y + z.z + z.w);
}

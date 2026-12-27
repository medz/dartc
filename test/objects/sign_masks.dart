import 'dart:typed_data';

// The signs of lanes, for each of their orders, and in a loop.

@pragma('vm:never-inline')
int f(Float32x4 v) => v.signMask;
@pragma('vm:never-inline')
int g(Int32x4 v) => v.signMask;
@pragma('vm:never-inline')
int h(Float64x2 v) => v.signMask;
void main() {
  for (var m = 0; m < 16; m++) {
    double s(int i) => m >> i & 1 == 1 ? -(i + 0.0) : i + 0.0;
    final v = Float32x4(s(0), s(1), s(2), s(3)),
        w = Int32x4.fromFloat32x4Bits(v),
        d = Float64x2(s(0), s(1));
    print(
      '$m ${f(v)} ${g(w)} ${g(w ^ Int32x4(5, 6, -7, 8))} ${h(d)} ${h(d.scale(-1))} ${v.lessThan(Float32x4.splat(1)).signMask}',
    );
  }
  final l = Float32x4List.fromList([
    for (var i = 0; i < 64; i++) Float32x4.splat(i.isOdd ? -1 : 1),
  ]);
  var n = 0;
  for (var i = 0; i < 64; i++) {
    n += l[i].signMask + (l[i] * l[63 - i]).signMask;
  }
  print(n);
}

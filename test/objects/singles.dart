import 'dart:typed_data';

// Singles that go from one list to another or into lanes without being doubles.

@pragma('vm:never-inline')
void join(Float32x4List to, Float32List from) {
  for (var i = 0; i < to.length; i++) {
    to[i] = Float32x4(
      from[4 * i],
      from[4 * i + 1],
      from[4 * i + 2],
      from[4 * i + 3],
    );
  }
}

@pragma('vm:never-inline')
Float32x4 repeated(Float32List from) {
  var sum = Float32x4.zero();
  for (var i = 0; i < from.length; i++) {
    sum += Float32x4.splat(from[i]).shuffle(i & 255);
  }
  return sum;
}

@pragma('vm:never-inline')
void moved(Float32List to, Float32List from, Float64List wide) {
  for (var i = 0; i < to.length; i++) {
    to[i] = from[to.length - 1 - i];
    wide[i] = from[i];
  }
}

/// Only one of the two in a half was a single before.
@pragma('vm:never-inline')
void mixed(Float32x4List to, Float32List from, double other) {
  for (var i = 0; i < to.length; i++) {
    to[i] = Float32x4(from[i], other, from[i] * other, from[i + 1]);
  }
}

@pragma('vm:never-inline')
Float32x4 ofBits(ByteData data, int at) => Float32x4(
  data.getFloat32(at),
  data.getFloat32(at + 4, Endian.little),
  -data.getFloat32(at),
  0,
);

String of(Float32x4 v) => '${v.x} ${v.y} ${v.z} ${v.w}';

void main() {
  final from = Float32List.fromList([
    ...[0.0, -0.0, 0.1, -2.5, 1e-45, 3.4e38, double.infinity, 1e-39],
    ...[double.negativeInfinity, 7, 1e10, -0.3, 16777217, 5, 6, -8],
  ]);
  var lanes = Float32x4List(4);
  final to = Float32List(16), wide = Float64List(16);
  join(lanes, from);
  print(lanes.map(of));
  mixed(lanes, from, .1);
  print(lanes.map(of));
  moved(to, from, wide);
  print(to);
  print(wide);
  print(of(repeated(Float32List.fromList([1, .1, -3, 1e-3, 5]))));
  final data = ByteData.sublistView(from);
  print(of(ofBits(data, 8)));
  final none = Float32List.fromList([double.nan, 1, double.nan, 2]);
  lanes = Float32x4List(1);
  join(lanes, none);
  print(of(lanes[0]));
}

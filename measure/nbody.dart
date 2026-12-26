import 'dart:math';

final class Body(this.x, this.y, this.z, this.vx, this.vy, this.vz, this.mass) {
  double x, y, z, vx, vy, vz;
  final double mass;
}

const solarMass = 4 * pi * pi, daysPerYear = 365.24;

List<Body> bodies() => [
  Body(0, 0, 0, 0, 0, 0, solarMass),
  Body(4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01, 1.66007664274403694e-03 * daysPerYear, 7.69901118419740425e-03 * daysPerYear, -6.90460016972063023e-05 * daysPerYear, 9.54791938424326609e-04 * solarMass),
  Body(8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01, -2.76742510726862411e-03 * daysPerYear, 4.99852801234917238e-03 * daysPerYear, 2.30417297573763929e-05 * daysPerYear, 2.85885980666130812e-04 * solarMass),
  Body(1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01, 2.96460137564761618e-03 * daysPerYear, 2.37847173959480950e-03 * daysPerYear, -2.96589568540237556e-05 * daysPerYear, 4.36624404335156298e-05 * solarMass),
  Body(1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01, 2.68067772490389322e-03 * daysPerYear, 1.62824170038242295e-03 * daysPerYear, -9.51592254519715870e-05 * daysPerYear, 5.15138902046611451e-05 * solarMass),
];

void offset(List<Body> all) {
  var px = 0.0, py = 0.0, pz = 0.0;
  for (final b in all) {
    px += b.vx * b.mass;
    py += b.vy * b.mass;
    pz += b.vz * b.mass;
  }
  all[0]
    ..vx = -px / solarMass
    ..vy = -py / solarMass
    ..vz = -pz / solarMass;
}

double energy(List<Body> all) {
  var e = 0.0;
  for (var i = 0; i < all.length; i++) {
    final b = all[i];
    e += 0.5 * b.mass * (b.vx * b.vx + b.vy * b.vy + b.vz * b.vz);
    for (var j = i + 1; j < all.length; j++) {
      final c = all[j];
      final dx = b.x - c.x, dy = b.y - c.y, dz = b.z - c.z;
      e -= b.mass * c.mass / sqrt(dx * dx + dy * dy + dz * dz);
    }
  }
  return e;
}

void advance(List<Body> all, double dt) {
  for (var i = 0; i < all.length; i++) {
    final b = all[i];
    for (var j = i + 1; j < all.length; j++) {
      final c = all[j];
      final dx = b.x - c.x, dy = b.y - c.y, dz = b.z - c.z;
      final d2 = dx * dx + dy * dy + dz * dz;
      final mag = dt / (d2 * sqrt(d2));
      b.vx -= dx * c.mass * mag;
      b.vy -= dy * c.mass * mag;
      b.vz -= dz * c.mass * mag;
      c.vx += dx * b.mass * mag;
      c.vy += dy * b.mass * mag;
      c.vz += dz * b.mass * mag;
    }
  }
  for (final b in all) {
    b.x += dt * b.vx;
    b.y += dt * b.vy;
    b.z += dt * b.vz;
  }
}

void main(List<String> args) {
  final all = bodies();
  offset(all);
  print(energy(all).toStringAsFixed(9));
  for (var i = 0; i < int.parse(args[0]); i++) {
    advance(all, 0.01);
  }
  print(energy(all).toStringAsFixed(9));
}

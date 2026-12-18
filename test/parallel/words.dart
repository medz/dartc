// With 128 trips the affine recurrence returns to its original residue.
// A parameter decides whether its caller keeps or increments that residue.
int cycle(int n) {
  var h = 37;
  for (var i = 0; i < n; i++) {
    h = (3 * h + 1) & 255;
  }
  return h;
}

int scalar(int n, double marker) {
  final value = cycle(n);
  return marker == 0.0 ? value : value + 1;
}

final class Trace() {
  int digits = 0;

  @override
  bool operator ==(Object other) {
    if (other is int) digits = digits * 10 + other;
    return false;
  }

  @override
  int get hashCode => 0;
}

Object? keep(Object? marker) => marker;

int tracked(int n, Object? marker, int digit) {
  final value = cycle(n);
  return marker == digit ? value : value + 1;
}

int pair(int n) => scalar(n, -0.0) + scalar(n, double.nan);

int ordered(int n, Object? marker) =>
    tracked(n, marker, 1) + tracked(n, marker, 2);

void main(List<String> args) {
  final marker = keep(Trace());
  final n = 24000000;
  if (args.length != 1) {
    print(pair(n));
  } else {
    print(ordered(n, marker));
  }
  print((marker as Trace).digits);
}

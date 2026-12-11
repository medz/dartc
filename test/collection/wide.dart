// Objects wider than a line of the heap. Each instance has more fields than
// a line holds, and its last field links the next one, so tracing reads a
// reference several lines into the object. A list of them stays reachable
// while lists larger than the young generation are made and dropped.

final class Wide(final int seed) {
  int f00 = 0;
  int f01 = 1;
  int f02 = 2;
  int f03 = 3;
  int f04 = 4;
  int f05 = 5;
  int f06 = 6;
  int f07 = 7;
  int f08 = 8;
  int f09 = 9;
  int f10 = 10;
  int f11 = 11;
  int f12 = 12;
  int f13 = 13;
  int f14 = 14;
  int f15 = 15;
  int f16 = 16;
  int f17 = 17;
  int f18 = 18;
  int f19 = 19;
  int f20 = 20;
  int f21 = 21;
  int f22 = 22;
  int f23 = 23;
  int f24 = 24;
  int f25 = 25;
  int f26 = 26;
  int f27 = 27;
  int f28 = 28;
  int f29 = 29;
  int f30 = 30;
  int f31 = 31;
  int f32 = 32;
  int f33 = 33;
  int f34 = 34;
  int f35 = 35;
  int f36 = 36;
  int f37 = 37;
  int f38 = 38;
  int f39 = 39;
  int f40 = 40;
  int f41 = 41;
  int f42 = 42;
  int f43 = 43;
  int f44 = 44;
  int f45 = 45;
  int f46 = 46;
  int f47 = 47;
  int f48 = 48;
  int f49 = 49;
  int f50 = 50;
  int f51 = 51;
  int f52 = 52;
  int f53 = 53;
  int f54 = 54;
  int f55 = 55;
  int f56 = 56;
  int f57 = 57;
  int f58 = 58;
  int f59 = 59;
  int f60 = 60;
  int f61 = 61;
  int f62 = 62;
  int f63 = 63;
  int f64 = 64;
  int f65 = 65;
  int f66 = 66;
  int f67 = 67;
  int f68 = 68;
  int f69 = 69;
  int f70 = 70;
  int f71 = 71;
  int f72 = 72;
  int f73 = 73;
  int f74 = 74;
  int f75 = 75;
  int f76 = 76;
  int f77 = 77;
  int f78 = 78;
  int f79 = 79;
  int f80 = 80;
  int f81 = 81;
  int f82 = 82;
  int f83 = 83;
  int f84 = 84;
  int f85 = 85;
  int f86 = 86;
  int f87 = 87;
  int f88 = 88;
  int f89 = 89;
  int f90 = 90;
  int f91 = 91;
  int f92 = 92;
  int f93 = 93;
  int f94 = 94;
  int f95 = 95;
  int f96 = 96;
  int f97 = 97;
  int f98 = 98;
  int f99 = 99;
  Wide? next;
}

Wide? build(int n) {
  if (n == 0) return null;
  final wide = Wide(n);
  wide.f57 = n * 3;
  wide.next = build(n - 1);
  return wide;
}

int sum(Wide? wide) => wide == null
    ? 0
    : wide.seed + wide.f00 + wide.f57 + wide.f99 + sum(wide.next);

// The kept list is made first and is old by the time the others are dropped.
int churn(Wide? kept, int times) =>
    times == 0 ? sum(kept) : sum(build(500)) + churn(kept, times - 1);

void main() {
  print(churn(build(300), 8));
}

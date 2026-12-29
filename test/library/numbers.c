#include "numbers.h"
#include <float.h>
#include <stdio.h>
#include <string.h>

static uint64_t bits(double x) {
  uint64_t u;
  memcpy(&u, &x, sizeof u);
  return u;
}

static int near(double actual, double expected) {
  uint64_t a = bits(actual), b = bits(expected);
  return a == b || a + 1 == b || b + 1 == a;
}

static int invalid(double x) { return x != x; }

int main(void) {
  collectNothing();
  // Truncated and Euclidean residues differ for negative dividends
  // including exact multiples. Cover both ends of the exponent range.
  if (bits(residue(-4, 2)) != bits(-0.0) || bits(modulo(-4, 2)) != 0 ||
      residue(-5.5, -2) != -1.5 || modulo(-5.5, -2) != 0.5 ||
      residue(DBL_MAX, 3) != 2 || bits(residue(0x1.4p-1072, 0x1p-1073)) != 1 ||
      !invalid(residue(1, 0)) || bits(signedInterval(0)) != bits(-0.0) ||
      bits(wrappedInterval(0)) != 0 || signedInterval(257) != -2.5 ||
      wrappedInterval(257) != 1 || signedInterval(-128) != 2) return 1;

  // Values at 1/2 and at the largest finite double, rounded from
  // high-precision series after reduction by integer multiples of pi/2.
  if (!near(sine(0.5), 0x1.eaee8744b05f0p-2) ||
      !near(cosine(0.5), 0x1.c1528065b7d50p-1) ||
      !near(tangent(0.5), 0x1.17b4f5bf3474ap-1) ||
      !near(sine(DBL_MAX), 0x1.452fc98b34e97p-8) ||
      !near(cosine(DBL_MAX), -0x1.fffe62ecfab75p-1) ||
      !near(tangent(DBL_MAX), -0x1.4530cfe729484p-8)) return 2;

  const double pi = 0x1.921fb54442d18p+1;
  // At the rounded value of pi/2 the tangent is large but finite.
  if (!near(tangent(pi / 2), 0x1.d02967c31cdb5p+53) ||
      bits(arcSine(-0.0)) != bits(-0.0) || bits(arcCosine(1)) != 0 ||
      arcCosine(-1) != pi || arcSine(-1) != -pi / 2 ||
      !near(arcSine(0.5), pi / 6) || !near(arcCosine(0.5), pi / 3) ||
      !near(arcTangent(0.5), 0x1.dac670561bb4fp-2) ||
      !near(angle(0.5, -1), 0x1.56c6e7397f5aep+1) ||
      !invalid(arcSine(2)) || !invalid(arcCosine(-2)) ||
      angle(-0.0, -0.0) != -pi || bits(angle(-0.0, 0.0)) != bits(-0.0) ||
      bits(root(-0.0)) != bits(-0.0)) return 3;

  double nan = root(-1), infinity = -logarithm(0);
  if (!invalid(nan) || infinity <= DBL_MAX ||
      angle(infinity, DBL_MAX) != pi / 2 || bits(angle(DBL_MAX, infinity)) != 0 ||
      angle(infinity, -DBL_MAX) != pi / 2 || angle(DBL_MAX, -infinity) != pi ||
      !invalid(sine(infinity)) ||
      !near(exponential(0.5), 0x1.a61298e1e069cp+0) ||
      !near(logarithm(DBL_MAX), 0x1.62e42fefa39efp+9) ||
      exponential(-infinity) != 0 || power(nan, -0.0) != 1 ||
      power(1, nan) != 1 || power(-0.0, -3) != -infinity ||
      power(-1, infinity) != 1 || !invalid(power(-2, 0.5)) ||
      power(2, 1024) != infinity || bits(power(2, -1075)) != 0 ||
      bits(power(2, -1074)) != 1 || power(-2, 3) != -8 ||
      !near(power(1.430950446709006, 914.8635030842345),
            0x1.f221975c99b0cp+472)) return 4;
  puts("numbers");
  return 0;
}

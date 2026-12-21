// The counted fold from loops.dart, written with each kind of loop that
// SSA builds. The first argument selects the kind, in the order below.
int fold(int end, int seed) {
  var x = seed, i = 0;
  while (i < end) {
    x = (x * 31 + i) & 0x7fffffff;
    i++;
  }
  return x;
}

// A do statement runs its body before the first test.
int foldDo(int end, int seed) {
  var x = seed, i = 0;
  do {
    x = (x * 31 + i) & 0x7fffffff;
    i++;
  } while (i < end);
  return x;
}

// A for statement without a condition leaves through its break.
int foldBreak(int end, int seed) {
  var x = seed;
  for (var i = 0; ; i++) {
    if (i >= end) break;
    x = (x * 31 + i) & 0x7fffffff;
  }
  return x;
}

// No bound on the number of iterations is known.
int steps(int n, int unused) {
  var count = 0;
  while (n > 1) {
    n = n % 2 == 0 ? n ~/ 2 : 3 * n + 1;
    count++;
  }
  return count;
}

void main(List<String> args) {
  final kind = int.parse(args[0]);
  final n = int.parse(args[1]), m = int.parse(args[2]);
  if (kind == 0) {
    print(fold(n, 37) + fold(m, 53));
  } else if (kind == 1) {
    print(foldDo(n, 37) + foldDo(m, 53));
  } else if (kind == 2) {
    print(foldBreak(n, 37) + foldBreak(m, 53));
  } else {
    print(steps(n, 0) + steps(m, 0));
  }
}

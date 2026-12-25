String afterFirst(String s, int end) => s.substring(1, end);

int mix(int n, int seed) {
  var sum = seed;
  for (; n > 0; n--) {
    sum = sum * 31 + n;
  }
  return sum;
}

/// The calls of [mix] are too short here to start a thread, but bring what
/// starts one. The copy that is long uses it.
void main(List<String> args) {
  var half = 'A\u{1D11E}z';
  for (var i = 0; i < 19; i++) {
    half = '$half$half';
  }
  final source = '$half$half', n = args.length;
  final end = n == 1 ? source.length + 1 : half.length + 4;
  try {
    final part = afterFirst(source, end);
    print(part == '\u{1D11E}z$half' && mix(n, 1) * mix(n, 2) == 2);
  } on RangeError {
    print(-1);
  }
}

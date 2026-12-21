String afterFirst(String s, int end) => s.substring(1, end);

void main(List<String> args) {
  var half = 'A\u{1D11E}z';
  for (var i = 0; i < 19; i++) {
    half = '$half$half';
  }
  final source = '$half$half';
  final end = args.length == 1 ? source.length + 1 : half.length + 4;
  try {
    final part = afterFirst(source, end);
    print(part == '\u{1D11E}z$half');
  } on RangeError {
    print(-1);
  }
}

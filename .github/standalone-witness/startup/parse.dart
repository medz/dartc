void main(List<String> args) {
  print(1);
  try {
    final n = int.parse(args.first);
    var total = 0;
    for (var round = 0; round < n; round++) {
      for (var i = 1; i < args.length; i++) {
        total += int.parse(args[i]);
      }
    }
    print(total);
  } on FormatException {
    print(-1);
  } on StateError {
    print(-2);
  }
}

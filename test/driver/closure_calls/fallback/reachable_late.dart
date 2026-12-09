int captured(int n) {
  late int value = n;
  return (() => value)();
}

void main(List<String> args) {
  print(captured(args.length + 4));
}

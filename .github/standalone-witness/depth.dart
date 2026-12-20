int squares(int n) => n < 1 ? 0 : n * n + squares(n - 1);

void main(List<String> args) {
  print(squares(int.parse(args.single)));
}

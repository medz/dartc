int checked(int n) {
  if (n == 0) throw 17;
  return n;
}

void main(List<String> args) {
  try {
    print(checked(args.length) + checked(6));
  } on int catch (e) {
    print(e);
  }
}

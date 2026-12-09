int fail(int n) => throw n;

int eight(int a, int b, int c, int d, int e, int f, int g, int h) =>
    fail(a + b + c + d + e + f + g + h);

int guarded(int n) {
  try {
    return eight(n, 2, 3, 4, 5, 6, 7, 8);
  } on int catch (error) {
    return error;
  }
}

void main(List<String> args) {
  print(guarded(args.length + 1));
}

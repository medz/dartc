int descend(int n) => n < 1 ? 0 : 1 + descend(n - 1);

int guarded(int n) {
  try {
    return descend(n);
  } on int {
    return -1;
  }
}

void main(List<String> args) {
  print(guarded(args.length + 6));
}

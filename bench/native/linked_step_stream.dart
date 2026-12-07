int step(int x, int y) {
  final sum = x + y;
  return sum < 0 ? y : sum;
}

int emit(int n, int depth) {
  if (depth < 1) {
    print(step(n, -1));
    return n + 1;
  }
  final next = depth + -1;
  final mid = emit(n, next);
  return emit(mid, next);
}

void main(List<String> args) {
  emit(args.length + -1000, 13);
}

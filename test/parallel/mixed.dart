int mix(int n, int hash) {
  if (n < 1) return hash;
  return mix(n - 1, hash * 31 + n);
}

int pair(int n) {
  final values = (mix(n, 37) * 3 + n, mix(n + 1, 53));
  return values.$1 - values.$2;
}

void main() {
  for (var i = 0; i < 1; i++) {
    print(pair(24000000 + i));
  }
}

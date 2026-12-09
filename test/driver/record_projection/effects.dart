int f() {
  print('f');
  return 7;
}

int g() {
  print('g');
  return 9;
}

void main() {
  print((f(), g()).$1);
  final nested = ((z: f(), a: g()).a, 11);
  print(nested.$1);
}

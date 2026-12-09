int f() {
  print('f');
  return 7;
}

int g() {
  print('g');
  return 9;
}

({int left, int right}) _pair(int x, int y) => (right: x, left: y);
({int left, int right}) _forward(({int left, int right}) p) => p;

void main() {
  print((f(), g()).$1);
  final nested = ((z: f(), a: g()).a, 11);
  print(nested.$1);
  print(_forward(_pair(f(), g())).left);
}

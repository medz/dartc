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

int _digits((int, {int last}) pair) => pair.$1 * 10 + pair.last;
int _choose(int n) => (_digits)(n < 0 ? (f(), last: 1) : (g(), last: 2));

set _seen(Object? value) {
  if (value is ({int x})) print(value.x);
}

int _castAndAssign(Object? value) => (_seen = value as ({int x})).x;

void main() {
  print((f(), g()).$1);
  final nested = ((z: f(), a: g()).a, 11);
  print(nested.$1);
  print(_forward(_pair(f(), g())).left);
  print(_choose(-1));
  print(_choose(0));
  print((_seen = (x: f())).x);
  print(_castAndAssign((x: 13)));
}

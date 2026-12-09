int f() {
  print('f');
  return 7;
}

int g() {
  print('g');
  throw StateError('record field failed');
}

void main() => print((f(), g()).$1);

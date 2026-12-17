class Counter() {
  int entered = 0;
  int exited = 0;
}

int advance(int n) => n + 1;

void visit(Counter c) {
  c.entered = advance(c.entered);
  if (c.entered == 100000) return;
  visit(c);
  c.exited++;
}

void main() {
  final c = Counter();
  try {
    visit(c);
  } on StackOverflowError {
    if (c.exited == 0) print(c.entered);
  }
}

extension type E(int value) {
  int read() => value;
}

int bound<T extends E?>(T x) => x.read(); // error 35: The method 'read' can't be unconditionally invoked because the receiver can be 'null'.
int receiver<T extends E>(T? x) => x.read(); // error 38: The method 'read' can't be unconditionally invoked because the receiver can be 'null'.

void main() {}

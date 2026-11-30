class C {
  T m<T>(T x) => x;
}

void show(C? c) => print((c?.m)<int>); // error 26: The function can't be unconditionally instantiated because it can be 'null'.

void main() => show(C());

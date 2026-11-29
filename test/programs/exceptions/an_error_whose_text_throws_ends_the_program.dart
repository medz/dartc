class Bad {
  @override
  String toString() => throw 'inner';
}

void main() {
  print('a'); // expect: a
  throw Bad();
}
// stderr: Unhandled exception:
// stderr: <Received error while converting exception to string>
// exit: 255

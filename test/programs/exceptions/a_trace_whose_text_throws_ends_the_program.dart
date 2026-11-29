class Trace implements StackTrace {
  @override
  String toString() => throw 'inner';
}

void main() {
  print('a'); // expect: a
  Error.throwWithStackTrace('boom', Trace());
}
// stderr: Unhandled exception:
// stderr: boom
// stderr: <Received error while converting stack trace to string>
// exit: 255

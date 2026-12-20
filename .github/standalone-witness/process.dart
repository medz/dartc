import 'dart:ffi';

void main() {
  final library = DynamicLibrary.process();
  try {
    final fn = library.lookupFunction<Int64 Function(Int64), int Function(int)>(
      'sample',
    );
    print(fn(21));
  } on ArgumentError {
    print(1);
  }
  try {
    final absent = library
        .lookupFunction<Double Function(Double), double Function(double)>(
          'cos',
        );
    print(absent(0.0) == 1.0 ? 2 : 3);
  } on ArgumentError {
    print(4);
  }
  library.close();
  try {
    final closed = library
        .lookupFunction<Int64 Function(Int64), int Function(int)>('sample');
    print(closed(21));
  } on StateError {
    print(5);
  }
}

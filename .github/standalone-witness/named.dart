import 'dart:ffi';

void main() {
  try {
    final first = DynamicLibrary.open('./choice.so');
    final alias = first;
    final second = DynamicLibrary.open('./choice.so');
    alias.close();
    try {
      final closed = first
          .lookupFunction<Int64 Function(Int64), int Function(int)>('sample');
      print(closed(100));
    } on StateError {
      print(6);
    }
    final fn = second.lookupFunction<Int64 Function(Int64), int Function(int)>(
      'sample',
    );
    print(fn(21));
    second.close();
    print(7);
  } on ArgumentError {
    print(8);
  }
}

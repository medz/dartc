import 'dart:ffi';

import 'loops.dart' show fold;

// The two loops can overlap until a native call separates them. Each
// scalar call checks the OS thread and appends a digit to the same log.
void main(List<String> args) {
  final library = DynamicLibrary.open(args[1]);
  final mark = library.lookupFunction<Int64 Function(Int64), int Function(int)>(
    'dartc_test_mark',
  );
  final n = int.parse(args.first);
  if (args.length == 2) {
    print(fold(n, 37) + fold(n + 1, 53) + mark(1) + mark(2));
  } else {
    print(fold(n, 37) + mark(1) + fold(n + 1, 53) + mark(2));
  }
  library.close();
}

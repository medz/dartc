import 'dart:ffi';

import 'types.dart';

// A single result slot cannot hold both of these live Points. A compiler
// must preserve the previous iteration's view or refuse this function.
void main() {
  final library = DynamicLibrary.open('./fixture');
  final origin = library
      .lookupFunction<Point Function(Int64, Int64), Point Function(int, int)>(
        'origin',
      );
  var previous = origin(0, 0);
  for (var i = 1; i < 4; i++) {
    final current = origin(i, i + 1);
    print(previous.x);
    previous = current;
  }
  library.close();
}

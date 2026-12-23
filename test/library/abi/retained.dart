import 'dart:ffi';

import 'types.dart';

// Both Points of an iteration are alive, so each has memory of its own.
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

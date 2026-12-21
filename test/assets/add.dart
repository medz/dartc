import 'dart:ffi';

import 'package:dartc/interop.dart';

/// What programs load as the asset `package:example/add`.
@Export<Int64 Function(Int64, Int64)>()
int add(int x, int y) => x + y;

int _calls = 0;

/// The process also provides abs. The offset identifies this image, and
/// the count is shared by two live handles to the same library.
@Export<Int32 Function(Int32)>(symbol: 'abs')
int counted(int x) {
  _calls++;
  return _calls * 100 - x;
}

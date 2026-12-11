@DefaultAsset('package:example/add')
library;

import 'dart:ffi';

/// Found in the library that supplies `package:example/add`.
@Native<Int64 Function(Int64, Int64)>()
external int add(int x, int y);

/// Never called, so its asset is not placed.
@Native<Void Function()>(assetId: 'package:example/unused')
external void unused();

void main() {
  print(add(2, 3));
}

@DefaultAsset('package:example/add')
library;

import 'dart:ffi';

/// Found in the library that supplies `package:example/add`.
@Native<Int64 Function(Int64, Int64)>()
external int add(int x, int y);

@Native<Int32 Function(Int32)>(symbol: 'abs')
external int fromDefault(int x);

@Native<Int32 Function(Int32)>(symbol: 'abs', assetId: 'explicit')
external int fromExplicit(int x);

@Native<Int32 Function(Int32)>(symbol: 'abs', assetId: 'unsupplied')
external int fromProcess(int x);

/// Not in that library, so found in the process, as `Native` documents.
@Native<Long Function(Long)>()
external int labs(int x);

/// Never called, so its asset is not placed.
@Native<Void Function()>(assetId: 'package:example/unused')
external void unused();

void main() {
  // All three declarations name abs, also in the process. A bad placement must
  // fail before even the first call can fall back to the process.
  print(fromDefault(-42));
  print(fromExplicit(-42));
  print(fromProcess(-42));
  print(add(2, 3));
  print(labs(-7));
}

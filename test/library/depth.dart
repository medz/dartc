import 'dart:ffi';

import 'package:dartc/interop.dart';

/// Each call has to return to the one before it. A stack of the host that is
/// too small for them [cannot be a caught
/// error](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12674-L12681).
@Export<Int64 Function(Int64)>()
int depth(int n) {
  try {
    return n == 0 ? 0 : 1 + depth(n - 1) * (n.isEven ? 1 : 3);
  } on StackOverflowError {
    return -1;
  }
}

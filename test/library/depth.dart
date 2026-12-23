import 'dart:ffi';

import 'package:dartc/interop.dart';

/// Each call has to return to the one before it. A stack of the host that is
/// too small for them [cannot be a caught
/// error](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12672-L12679).
@Export<Int64 Function(Int64)>()
int depth(int n) {
  try {
    return n == 0 ? 0 : 1 + depth(n - 1) * (n.isEven ? 1 : 3);
  } on StackOverflowError {
    return -1;
  }
}

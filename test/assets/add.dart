import 'dart:ffi';

import 'package:dartc/interop.dart';

/// What programs load as the asset `package:example/add`.
@Export<Int64 Function(Int64, Int64)>()
int add(int x, int y) => x + y;

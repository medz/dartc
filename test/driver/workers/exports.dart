import 'dart:ffi';

import 'package:dartc/interop.dart';

import 'choice.dart';
import 'offset.dart';

@Export<Int64 Function(Int64, Int64)>()
int shifted(int x, int y) => twicePlus(x, y);

@Export<Int64 Function(Int64, Int64)>()
int chosen(int x, int y) => choose(x, y);

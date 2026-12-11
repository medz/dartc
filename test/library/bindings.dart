import 'dart:ffi';

import 'package:dartc/interop.dart';

// Storing the initial value and its bound flag materializes constants.
// Each page offset must relocate the store that follows the constant.
int balance = 10;

@Export<Int64 Function(Int64)>()
int deposit(int amount) => balance = balance + amount;

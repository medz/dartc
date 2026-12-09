import 'dart:ffi';

import 'package:dartc/interop.dart';

import '../../programs/classes/objects_keep_identity_across_calls.dart';

@Export<Int64 Function(Int64, Int64)>()
int exercise(int value, int choice) =>
    throughBase(choice < 0 ? Counter(value) : Offset(value), value);

import 'dart:ffi';

import 'package:dartc/ffi.dart';

@Native<Pointer<Void> Function(Size)>()
external Pointer<Void> malloc(int bytes);

@Export<Pointer<Void> Function(Size)>()
Pointer<Void> block(int bytes) => malloc(bytes);

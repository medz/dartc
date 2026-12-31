import 'dart:ffi';

import 'package:dartc/interop.dart';

final class _Held implements Finalizable;

final _kept = <Object>[];

/// Has C hear of the end of the library, which starts no isolates.
@Export<Void Function(Pointer<NativeFinalizerFunction>, Pointer<Void>)>()
void hold(Pointer<NativeFinalizerFunction> ended, Pointer<Void> token) {
  final held = _Held();
  final finalizer = NativeFinalizer(ended)..attach(held, token);
  _kept.addAll([held, finalizer]);
}

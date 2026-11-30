import 'dart:ffi';

void f() {}

void main() {
  NativeCallable<Void Function()>.isolateGroupBound(f); // error 3: Not supported yet: this callable.
}

import 'dart:ffi';

void f(Object value) {}

void main() {
  NativeCallable<Void Function(Handle)>.listener(f); // error 3: Not supported yet: a C function of type Void Function(Handle).
}

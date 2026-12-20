import 'dart:ffi';

typedef Unary = Int64 Function(Int64);

int next(int n) => n + 1;

void main(List<String> args) {
  final local = NativeCallable<Unary>.isolateLocal(next, exceptionalReturn: -1);
  // Materialize the native entry without importing a host library.
  local.nativeFunction;
  if (!local.keepIsolateAlive) throw 1;
  final count = args.length;
  if (count == 0) {
    local.close();
    local.close();
  } else if (count == 2) {
    local.keepIsolateAlive = false;
  }
  print(17);
}

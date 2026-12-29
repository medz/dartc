import 'dart:ffi';
import 'dart:isolate';

@Native<Pointer<Int64> Function(Size)>()
external Pointer<Int64> malloc(int bytes);

@Native<Void Function(Pointer<Int64>)>()
external void free(Pointer<Int64> memory);

/// How often memory of C that this isolate holds changed under it.
int changes(int seed) {
  var changed = 0;
  for (var i = seed; i < seed + 300000; i++) {
    final first = malloc(24)..value = i;
    final second = malloc(24)..value = ~i;
    if (first.value != i || second.value != ~i) changed++;
    free(first);
    free(second);
  }
  return changed;
}

// The C library keeps memory for each thread, which only works if it knows the
// threads of the isolates.
void main() async => print(
  await Future.wait([
    for (var i = 0; i < 4; i++) Isolate.run(() => changes(i << 32)),
  ]),
);

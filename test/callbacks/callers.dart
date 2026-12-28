// The callers of a function that waits for C keep their objects in registers,
// which C puts where only it knows.
import 'dart:ffi';

typedef Local = Int64 Function(Int64);
typedef Address = Pointer<NativeFunction<Local>>;

final busy = DynamicLibrary.open('./host')
    .lookupFunction<Int64 Function(Address, Int64), int Function(Address, int)>(
      'busy',
    );
late final Address back;

/// Uses the memory of what the collector gave back.
int overwrite(int n) {
  var last = <int>[];
  for (var i = 0; i < 100; i++) {
    last = List.filled(1 + (last.length & 3), -1);
  }
  return n + last[0];
}

/// Each call keeps five objects while others run.
int hold(int depth, int inside) {
  final a = List.filled(depth + 1, depth), b = List.filled(depth + 2, 1);
  final c = List.filled(depth + 3, 2), d = List.filled(depth + 4, 3);
  final e = List.filled(depth + 5, 4);
  final found = depth == 0 ? leave(1, inside) : hold(depth - 1, inside);
  return found + a[depth] + b[depth] + c[depth] + d[depth] + e[depth];
}

/// Keeps nothing itself. It calls itself twice, so that no caller contains it.
int leave(int times, int inside) => times == 0
    ? busy(back, inside)
    : leave(times - 1, inside) + leave(times - 1, inside);

int answer(int inside) {
  if (inside < 0) return overwrite(1);
  return overwrite(inside == 0 ? 1 : hold(2, inside - 1) + 1);
}

void main() {
  final callable = NativeCallable<Local>.isolateLocal(
    answer,
    exceptionalReturn: 0,
  );
  back = callable.nativeFunction;
  for (var i = 0; i < 4; i++) {
    print(hold(i, i));
  }
  callable.close();
}

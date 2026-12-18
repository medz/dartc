import 'dart:ffi';

final sameThread = DynamicLibrary.process()
    .lookupFunction<Int64 Function(), int Function()>('dartc_test_owner');

int state = 0;
int foreign(int value) {
  if (sameThread() != 1) throw 'not on the caller thread';
  state = state * 10 + value;
  return state;
}

// Three times h plus one modulo 256 returns to h after 128 steps.
// The two loop lengths therefore give 37 and 3 * 53 + 1.
int mix(int n, int h) {
  for (var i = 0; i < n; i++) {
    h = (h * 3 + 1) & 255;
  }
  return h;
}

int together(int n) => mix(n, 37) + mix(n + 1, 53) + foreign(7);
int ordered(int n) => mix(n, 37) + foreign(2) + mix(n + 1, 53) + foreign(3);
void main(List<String> args) {
  if (args.isEmpty) {
    print(together(24000000));
  } else {
    print(ordered(24000000));
  }
  print(state);
}

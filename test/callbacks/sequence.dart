import 'dart:ffi';

typedef Notice = Void Function(Int64);
typedef Address = Pointer<NativeFunction<Notice>>;
typedef Sequence = Void Function(Address, Address, Address);

final class Step(final int value);

void main() {
  final lib = DynamicLibrary.open('./host');
  final send = lib
      .lookupFunction<Sequence, void Function(Address, Address, Address)>(
        'sequence',
      );
  var step = Step(0);
  late final NativeCallable<Notice> start;
  start = NativeCallable<Notice>.isolateLocal((int n) {
    start.close();
    step = Step(n);
    if (n == 1) throw n;
  });
  final first = NativeCallable<Notice>.listener((int n) {
    if (step.value != 2 * n - 1) print(n);
    step = Step(step.value + 1);
  });
  final second = NativeCallable<Notice>.listener((int n) {
    if (step.value != 2 * n) print(n);
    step = Step(step.value + 1);
    if (n == 31) print(step.value);
  });
  send(start.nativeFunction, first.nativeFunction, second.nativeFunction);
  // Both listeners close before the first delivery. The queued calls
  // still share the same context, including the update after self-close.
  first.close();
  second.close();
  lib.close();
  print(step.value);
}

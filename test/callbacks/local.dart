import 'dart:ffi';

typedef Local = Int64 Function(Int64);
typedef Address = Pointer<NativeFunction<Local>>;

/// The last argument seen, written while C runs.
int last = 0;

final class Cell(final int value);

int respond(int n) {
  last = n;
  if (n < 0) throw 'negative';
  return n + 1;
}

int checked(int n) {
  if (n < 0) throw n;
  return n;
}

void main(List<String> args) {
  final lib = DynamicLibrary.open('./host');
  final invoke = lib
      .lookupFunction<
        Int64 Function(Address, Int64),
        int Function(Address, int)
      >('invoke');
  final local = NativeCallable<Local>.isolateLocal(
    respond,
    exceptionalReturn: -7,
  );
  if (args.length == 1) {
    final wrong = lib
        .lookupFunction<Void Function(Address), void Function(Address)>(
          'wrong_thread',
        );
    wrong(local.nativeFunction);
  }
  last = 1;
  print(invoke(local.nativeFunction, 41));
  print(last);
  local.close();
  local.close();
  var state = Cell(0);
  int next(int n) => state.value + checked(n);
  for (var i = 0; i < 128; i++) {
    final captured = NativeCallable<Local>.isolateLocal((int n) {
      state = Cell(next(n));
      return state.value;
    }, exceptionalReturn: -13);
    final result = invoke(captured.nativeFunction, 2);
    captured.close();
    if (result != (i + 1) * 200 - 13) throw i;
  }
  print(state.value);
  lib.close();
}

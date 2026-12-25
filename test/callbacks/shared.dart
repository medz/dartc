import 'dart:ffi';

typedef Local = Int64 Function(Int64);
typedef Address = Pointer<NativeFunction<Local>>;

final class Node(final int value, final Node? next);

/// Threads can share two calls of this.
int sum(int count, int factor) {
  var result = 0;
  for (var i = 0; i < count; i++) {
    result += i * factor;
  }
  return result;
}

int respond(int n) {
  Node? list;
  for (var i = 0; i <= 50; i++) {
    list = Node(i, list);
  }
  return n + list!.value;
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
    exceptionalReturn: 0,
  );
  final count = args.length + 4;
  var total = 0;
  // C saves the registers that hold these, where only it finds them again.
  for (var i = 0; i < 20; i++) {
    final first = Node(i, null), second = Node(count, first);
    final list = [i, count], text = '$i of $count';
    total += invoke(local.nativeFunction, i);
    total += first.value + second.next!.value + list[0] + text.length;
  }
  local.close();
  print(total);
  print(sum(count, 3) + sum(count + 1, 5));
}

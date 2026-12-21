import 'dart:ffi';

// Keep all allocations live at the first print. Overlapping slots would
// change a byte read by a caller as the recursion unwinds.
int hold(int left, int width) {
  final library = DynamicLibrary.process();
  final allocate = library
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final release = library
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final bytes = allocate(width);
  bytes[0] = left;
  bytes[width - 1] = left;
  var previous = 0;
  if (left == 1) {
    print(left);
  } else {
    previous = hold(left - 1, width);
  }
  final sum = previous + bytes[0] + bytes[width - 1];
  release(bytes);
  library.close();
  return sum;
}

void main(List<String> args) {
  print(hold(int.parse(args.first), int.parse(args[1])));
}

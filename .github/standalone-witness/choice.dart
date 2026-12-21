import 'dart:ffi';

void side() {
  final x = DynamicLibrary.open('./optional.so');
  x.close();
}

void main(List<String> args) {
  if (args.length == 1) side();
  final lib = DynamicLibrary.process();
  final alloc = lib
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final release = lib
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final bytes = alloc(1);
  bytes[0] = 42;
  print(bytes[0]);
  release(bytes);
  lib.close();
}

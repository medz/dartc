import 'dart:ffi';

void main(List<String> args) {
  final process = DynamicLibrary.process();
  final allocate = process
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final release = process
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final bytes = allocate(32);
  bytes[31] = 41;
  if (args.length == 1) {
    final provider = DynamicLibrary.open('./optional.so');
    final exchange = provider
        .lookupFunction<
          Pointer<Uint8> Function(Pointer<Uint8>),
          Pointer<Uint8> Function(Pointer<Uint8>)
        >('exchange');
    final result = exchange(bytes);
    provider.close();
    print(result[31]);
    release(result);
  } else {
    release(bytes);
    print(7);
  }
  process.close();
}

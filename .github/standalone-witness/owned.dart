import 'dart:ffi';

void main() {
  final library = DynamicLibrary.open('./owned.so');
  final take = library
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  final give = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final resource = take(32);
  give(resource);
  library.close();
  print(7);
}

import 'dart:ffi';

void main() {
  final api = DynamicLibrary.open('./api');
  api.lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
    'start',
  )(NativeApi.initializeApiDLData);
  final concurrent = api.lookupFunction<Int Function(Int), int Function(int)>(
    'concurrent',
  );
  print([
    for (final size in const [0, 1, 2, 5, 1]) concurrent(size),
  ]);
}

import 'dart:io';
import 'dart:ffi';
import 'dart:typed_data';

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Size)>(
  symbol: 'memcmp',
  isLeaf: true,
)
external int memcmp(Pointer<Uint8> a, Pointer<Uint8> b, int size);
Stream<int> f() async* {
  yield 3;
  yield 4;
}

void main() async {
  final a = Uint8List.fromList([65, 66, 67]);
  print(memcmp(a.address, a.address, 3));
  print(await f().toList());
  if (pid < 0) stdout.add(a);
}

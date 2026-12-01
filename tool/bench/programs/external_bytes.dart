import 'dart:ffi';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> allocate(int bytes);
@Native<Void Function(Pointer<Uint8>)>(symbol: 'free')
external void release(Pointer<Uint8> bytes);

void main() {
  const length = 65536;
  final pointer = allocate(length);
  final bytes = pointer.asTypedList(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = i;
  }
  final words = bytes.buffer.asByteData();
  var sum = 0;
  for (var round = 0; round < 40; round++) {
    for (var i = 0; i < length; i += 4) {
      final word = words.getUint32(i, Endian.host);
      sum = (sum + word) & 0xffffffff;
      words.setUint32(i, sum, Endian.host);
    }
  }
  release(pointer);
  print(sum);
}

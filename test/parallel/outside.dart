import 'dart:ffi';
import 'dart:typed_data';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc', isLeaf: true)
external Pointer<Uint8> allocate(int bytes);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'free', isLeaf: true)
external void release(Pointer<Uint8> pointer);

void main() {
  const n = 8 * 1024 * 1024 + 19;
  final buffer = allocate(n + 8);
  final outside = buffer.asTypedList(n + 8);
  final data = Uint8List(n + 8);
  for (var i = 0; i < n + 8; i++) {
    data[i] = i + 127;
  }
  outside.setRange(4, n + 4, data, 3);
  data.setRange(1, n + 1, outside, 4);
  release(buffer);
  for (var i = 0; i < n; i++) {
    if (data[i + 1] != ((i + 130) & 255)) throw StateError('byte $i');
  }
  try {
    data.setRange(0, n + 9, data);
  } on RangeError {
    print(data[1]);
  }
}

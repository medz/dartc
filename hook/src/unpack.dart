import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'lzma2.dart';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> _allocate(int length);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'free')
external void _free(Pointer<Uint8> block);

/// Supplies the normalized resource to the installation linker on the build host.
T withResource<T>(Uint8List wire, T Function(Uint8List) use) {
  final fields = ByteData.sublistView(wire);
  if (wire.length < 64 || ascii.decode(wire.sublist(0, 8)) != 'DARTCZ03') {
    throw const FormatException('Unknown dartc resource format.');
  }
  final end = fields.getUint64(wire.length - 8) >>> 3;
  final size = fields.getInt64(8, .little);
  if (end <= 16 || end > wire.length - 9 || size < 64 || size & 63 != 0) {
    throw const FormatException('Invalid dartc resource length.');
  }
  final scratch = (wire.length + size + 7) & ~7;
  final memory = _allocate(scratch + decoderWorkspaceBytes);
  if (memory == nullptr) throw OutOfMemoryError();
  try {
    memory.asTypedList(wire.length).setAll(0, wire);
    final raw = memory + wire.length;
    if (lzDecode(
          memory.address + 16,
          memory.address + end,
          raw.address,
          raw.address + size,
          memory.address + scratch,
        ) !=
        1) {
      throw const FormatException('Invalid dartc resource.');
    }
    final data = raw.asTypedList(size);
    final length = ByteData.sublistView(data).getUint64(8, .little);
    return use(Uint8List.sublistView(data, 16, 16 + length));
  } finally {
    _free(memory);
  }
}

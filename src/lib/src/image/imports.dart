import 'dart:typed_data';

import 'bytes.dart';

export 'package:dartc_driver/dartc_driver.dart' show arm64Stubs, arm64StubBytes;

const x64StubBytes = 8;

/// The same for x64, where they change nothing.
Uint8List x64Stubs(List<String> names, int address, int slots) {
  final out = ByteWriter(.little);
  for (var i = 0; i < names.length; i++) {
    final at = address + i * x64StubBytes, slot = slots + i * 8;
    out
      ..u8(0xff) // jmp [rip + ..]
      ..u8(0x25)
      ..u32(slot - (at + 6))
      ..u16(0x9090); // nop
  }
  return out.finish();
}

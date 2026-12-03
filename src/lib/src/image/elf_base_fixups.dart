import 'dart:typed_data';

import 'bytes.dart';
import 'relocate.dart';

typedef ElfObjectRelocation = ({
  bool writable,
  int offset,
  String target,
  int addend,
});

/// Relative addresses in file-backed slots that the resolver fills in.
final class ElfBaseFixups(final Set<ElfObjectRelocation> sites) {
  ElfObjectRelocation get first => sites.first;
  int get tapeBytes => sites.length * 8;

  /// The first addend is returned by IRELATIVE. The remaining pairs are
  /// the image-relative slot offset and addend for each direct store.
  Uint8List tape(
    int Function(ElfObjectRelocation) slot,
    int Function(ElfObjectRelocation) target,
  ) {
    final bytes = Uint8List(tapeBytes);
    final words = ByteData.sublistView(bytes)
      ..setUint32(0, target(first), .little)
      ..setUint32(4, sites.length - 1, .little);
    var at = 8;
    for (final fixup in sites.skip(1)) {
      words
        ..setUint32(at, slot(fixup), .little)
        ..setUint32(at + 4, target(fixup), .little);
      at += 8;
    }
    return bytes;
  }

  static ElfBaseFixups? pack(
    List<ElfObjectRelocation> fixups, {
    required Map<String, int> imports,
    required int backedBytes,
    required int addendLimit,
    required int stubBytes,
    required int alignment,
  }) {
    final candidates = [
      for (final fixup in fixups)
        if (!imports.containsKey(fixup.target) &&
            fixup.addend >= 0 &&
            fixup.addend <= addendLimit &&
            (!fixup.writable || fixup.offset + 8 <= backedBytes))
          fixup,
    ];
    final tapeBytes = candidates.length * 8;
    final alignmentSlack = 2 * alignment + 48;
    if ((candidates.length - 1) * 24 <=
        tapeBytes + stubBytes + alignmentSlack) {
      return null;
    }
    candidates.sort((a, b) {
      if (a.writable != b.writable) return a.writable ? 1 : -1;
      return a.offset.compareTo(b.offset);
    });
    return ElfBaseFixups(candidates.toSet());
  }

  /// The loader calls this leaf before sealing RELRO. It returns the first
  /// fixed address for IRELATIVE to store, and writes all subsequent slots.
  static Uint8List arm64(int at, int table) {
    final out = ByteWriter(.little)
      ..u32(0xd503245f) // bti c
      ..u32(0x90000001 | pageField(at + 4, 0, 'ELF fixup resolver'))
      ..u32(0x90000002 | pageField(at + 8, table, 'ELF fixup resolver'))
      ..u32(0x91000042 | ((table & 0xfff) << 10)) // add x2, x2, #tableLo
      ..u32(0x28c11840) // ldp w0, w6, [x2], #8
      ..u32(0x8b010000) // add x0, x0, x1
      ..u32(0x28c11444) // loop: ldp w4, w5, [x2], #8
      ..u32(0x8b0100a5) // add x5, x5, x1
      ..u32(0xf8246825) // str x5, [x1, x4]
      ..u32(0x710004c6) // subs w6, w6, #1
      ..u32(0x54ffff81) // b.ne loop
      ..u32(0xd65f03c0); // ret
    return out.finish();
  }

  static Uint8List x64(int at, int table) {
    final out = ByteWriter(.little)..bytes([0xf3, 0x0f, 0x1e, 0xfa]); // endbr64
    void address(int modRm, int target) => out
      ..bytes([0x48, 0x8d, modRm]) // lea ..., [rip + ...]
      ..u32(target - (at + out.length + 4));
    address(0x15, 0);
    address(0x35, table);
    out
      ..bytes([0x8b, 0x06]) // mov eax, [rsi]
      ..bytes([0x44, 0x8b, 0x46, 0x04]) // mov r8d, [rsi + 4]
      ..bytes([0x48, 0x83, 0xc6, 0x08]) // add rsi, 8
      ..bytes([0x48, 0x01, 0xd0]) // add rax, rdx
      ..bytes([0x8b, 0x0e]) // loop: mov ecx, [rsi]
      ..bytes([0x8b, 0x7e, 0x04]) // mov edi, [rsi + 4]
      ..bytes([0x48, 0x01, 0xd7]) // add rdi, rdx
      ..bytes([0x48, 0x89, 0x3c, 0x0a]) // mov [rdx + rcx], rdi
      ..bytes([0x48, 0x83, 0xc6, 0x08]) // add rsi, 8
      ..bytes([0x41, 0xff, 0xc8]) // dec r8d
      ..bytes([0x75, 0xeb]) // jnz loop
      ..u8(0xc3); // ret
    return out.finish();
  }
}

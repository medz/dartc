import 'dart:typed_data';

/// CPUID leaf 7 reports SHA extensions, leaf 1 reports SSSE3 and SSE4.1.
final x64ShaProbe = Uint8List.fromList([
  0x53, // PUSH RBX (callee-saved).
  0x31, 0xc0, 0x0f, 0xa2, 0x83, 0xf8, 7, 0x72, 0x28, // CPUID.0 >= 7.
  0xb8, 1, 0, 0, 0, 0x0f, 0xa2, // CPUID.1.
  0x81, 0xe1, 0, 2, 8, 0, 0x81, 0xf9, 0, 2, 8, 0, // ECX bits 9 and 19.
  0x75, 0x13,
  0xb8, 7, 0, 0, 0, 0x31, 0xc9, 0x0f, 0xa2, // CPUID.7.0.
  0xc1, 0xeb, 29, 0x89, 0xd8, 0x83, 0xe0, 1, 0x5b, 0xc3,
  0x31, 0xc0, 0x5b, 0xc3, // Unsupported CPU.
]);

/// The SysV registers RDI, RSI, RDX and RCX carry the input, end, round
/// constants and expected digest. All XMM registers are caller-saved.
Uint8List x64Sha256() {
  final a = _Xmm();
  a.load(1, 2, 256);
  a.load(2, 2, 272);
  a.load(12, 2, 288);
  a.shuffle(3, 1, 0xb1);
  a.shuffle(2, 2, 0x1b);
  a.move(1, 3);
  a.align(1, 2, 8);
  a.blend(2, 3, 0xf0);
  final check = a.jump([0xe9]);
  final loop = a.bytes.length;
  a.move(9, 1);
  a.move(10, 2);
  for (var i = 0; i < 4; i++) {
    a.load(5 + i, 7, 16 * i);
    a.rr([0x66, 0x0f, 0x38, 0x00], 5 + i, 12); // PSHUFB reverses each word.
  }
  for (var group = 0; group < 16; group++) {
    final w = 5 + group % 4;
    a.load(0, 2, 16 * group);
    a.add(0, w);
    a.rr([0x0f, 0x38, 0xcb], 2, 1); // SHA256RNDS2 uses XMM0.
    a.shuffle(0, 0, 0x0e);
    a.rr([0x0f, 0x38, 0xcb], 1, 2);
    if (group < 12) {
      a.rr([0x0f, 0x38, 0xcc], w, 5 + (group + 1) % 4); // SHA256MSG1.
      final last = 5 + (group + 3) % 4;
      a.move(11, last);
      a.align(11, 5 + (group + 2) % 4, 4);
      a.add(w, 11);
      a.rr([0x0f, 0x38, 0xcd], w, last); // SHA256MSG2.
    }
  }
  a.add(1, 9);
  a.add(2, 10);
  a.bytes.addAll([0x48, 0x83, 0xc7, 64]); // ADD RDI,64.
  a.bind(check, a.bytes.length);
  a.bytes.addAll([0x48, 0x39, 0xf7]); // CMP RDI,RSI.
  a.bind(a.jump([0x0f, 0x82]), loop); // JB.
  a.shuffle(3, 1, 0x1b);
  a.shuffle(2, 2, 0xb1);
  a.move(1, 3);
  a.blend(1, 2, 0xf0);
  a.align(2, 3, 8);
  a.load(3, 1, 0);
  a.load(4, 1, 16);
  a.rr([0x66, 0x0f, 0xef], 1, 3);
  a.rr([0x66, 0x0f, 0xef], 2, 4); // PXOR.
  a.rr([0x66, 0x0f, 0xeb], 1, 2);
  a.rr([0x66, 0x0f, 0x38, 0x17], 1, 1); // POR, PTEST.
  a.bytes.addAll([
    0x0f,
    0x94,
    0xc0,
    0x0f,
    0xb6,
    0xc0,
    0xc3,
  ]); // SETE, MOVZX, RET.
  return Uint8List.fromList(a.bytes);
}

final class _Xmm() {
  final bytes = <int>[];
  void move(int d, int r) => rr([0x66, 0x0f, 0x6f], d, r);
  void add(int d, int r) => rr([0x66, 0x0f, 0xfe], d, r);
  void align(int d, int r, int n) => rr([0x66, 0x0f, 0x3a, 0x0f], d, r, n);
  void blend(int d, int r, int n) => rr([0x66, 0x0f, 0x3a, 0x0e], d, r, n);
  void shuffle(int d, int r, int n) => rr([0x66, 0x0f, 0x70], d, r, n);
  void op(List<int> code, int d, int r) {
    final prefix = code[0] == 0x0f ? 0 : 1;
    if (prefix != 0) bytes.add(code[0]);
    final rex = 0x40 | (d >>> 3) << 2 | r >>> 3;
    if (rex != 0x40) bytes.add(rex);
    bytes.addAll(code.skip(prefix));
  }

  void rr(List<int> code, int d, int r, [int? imm]) {
    op(code, d, r);
    bytes.add(0xc0 | (d & 7) << 3 | r & 7);
    if (imm != null) bytes.add(imm);
  }

  void load(int d, int r, int offset) {
    op([0xf3, 0x0f, 0x6f], d, r); // MOVDQU.
    final mode = offset == 0
        ? 0
        : offset < 128
        ? 0x40
        : 0x80;
    bytes.add(mode | (d & 7) << 3 | r);
    if (mode == 0x40) bytes.add(offset);
    if (mode == 0x80) bytes.addAll([offset & 255, offset >>> 8, 0, 0]);
  }

  int jump(List<int> opcode) {
    bytes.addAll(opcode);
    final at = bytes.length;
    bytes.addAll([0, 0, 0, 0]);
    return at;
  }

  void bind(int at, int target) {
    final n = target - at - 4;
    for (var i = 0; i < 4; i++) {
      bytes[at + i] = (n >>> (8 * i)) & 255;
    }
  }
}

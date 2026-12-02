import 'dart:typed_data';

/// x0..x3 hold the padded input, end, constants and expected digest. The
/// initial digest follows the 64 round constants. Only caller-saved SIMD
/// registers are used, so the kernel needs no stack or runtime state.
Uint8List armSha256() {
  final words = <int>[];
  void load(int v, int x, int slot) =>
      words.add(0x3dc00000 | slot << 10 | x << 5 | v);
  void op(int encoding, int d, int n, int m) =>
      words.add(encoding | m << 16 | n << 5 | d);
  void move(int d, int n) => op(0x4ea01c00, d, n, n); // ORR.
  void add(int d, int n, int m) => op(0x4ea08400, d, n, m); // ADD .4S.
  load(0, 2, 16);
  load(1, 2, 17);
  final check = words.length;
  words.add(0);
  final loop = words.length;
  move(2, 0);
  move(3, 1);
  for (var i = 0; i < 4; i++) {
    final v = 4 + i;
    load(v, 0, i);
    words.add(0x6e200800 | v << 5 | v); // REV32.
  }
  for (var group = 0; group < 16; group++) {
    final w = 4 + group % 4;
    load(16, 2, group);
    add(16, 16, w);
    move(17, 2);
    op(0x5e004000, 2, 3, 16); // SHA256H.
    op(0x5e005000, 3, 17, 16); // SHA256H2.
    if (group < 12) {
      words.add(0x5e282800 | (4 + (group + 1) % 4) << 5 | w); // SHA256SU0.
      op(0x5e006000, w, 4 + (group + 2) % 4, 4 + (group + 3) % 4); // SHA256SU1.
    }
  }
  add(0, 0, 2);
  add(1, 1, 3);
  words.add(0x91010000); // ADD x0, x0, #64.
  words[check] = 0x14000000 | (words.length - check); // B to the length test.
  words.add(0xeb01001f); // CMP x0, x1.
  words.add(0x54000003 | ((loop - words.length) & 0x7ffff) << 5); // B.LO.
  load(4, 3, 0);
  load(5, 3, 1);
  op(0x6e201c00, 0, 0, 4); // EOR.
  op(0x6e201c00, 1, 1, 5);
  op(0x4ea01c00, 0, 0, 1); // ORR.
  // UMAXV, FMOV, CMP, CSET and RET reduce the difference to a boolean.
  words.addAll([0x6eb0a800, 0x1e260000, 0x7100001f, 0x1a9f17e0, 0xd65f03c0]);
  return Uint32List.fromList(words).buffer.asUint8List();
}

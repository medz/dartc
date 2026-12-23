part of '../dartc_x86_64.dart';

enum X64Condition(final int bits) {
  below(2),
  aboveOrEqual(3),
  equal(4),
  notEqual(5),
  belowOrEqual(6),
  above(7),
  negative(8),
  nonNegative(9),
  parity(10),
  noParity(11),
  less(12),
  greaterOrEqual(13),
  lessOrEqual(14),
  greater(15);

  X64Condition get inverse => values[index ^ 1];
}

/// The same three bits select the register and immediate forms.
enum Alu(final int bits) {
  add(0),
  or(1),
  adc(2),
  sbb(3),
  and(4),
  sub(5),
  xor(6),
  cmp(7),
}

enum Shift(final int bits) {
  ror(1),
  shl(4),
  shr(5),
  sar(7),
}

/// Register instructions on XMM registers. The high byte of a three-byte
/// opcode is the mandatory prefix, which precedes REX.
enum Sse(final int opcode, [final int? predicate]) {
  sqrtsd(0xf20f51),
  addsd(0xf20f58),
  mulsd(0xf20f59),
  subsd(0xf20f5c),
  divsd(0xf20f5e),
  movapd(0x660f28),
  ucomisd(0x660f2e),
  cvtss2sd(0xf30f5a),
  cvtsd2ss(0xf20f5a),
  addpd(0x660f58),
  subpd(0x660f5c),
  mulpd(0x660f59),
  divpd(0x660f5e),
  punpcklbw(0x660f60),
  punpcklwd(0x660f61),
  punpcklqdq(0x660f6c),
  pshufd(0x660f70),
  pshuflw(0xf20f70),
  pshufhw(0xf30f70),
  paddb(0x660ffc),
  paddw(0x660ffd),
  paddd(0x660ffe),
  paddq(0x660fd4),
  psadbw(0x660ff6),
  psubb(0x660ff8),
  psubw(0x660ff9),
  psubd(0x660ffa),
  psubq(0x660ffb),
  pand(0x660fdb),
  por(0x660feb),
  pxor(0x660fef),
  cmpltpd(0x660fc2, 1),
  cmplepd(0x660fc2, 2),
  pcmpeqb(0x660f74),
  pcmpeqw(0x660f75),
  pcmpeqd(0x660f76),
  pcmpgtb(0x660f64),
  pcmpgtw(0x660f65),
  pcmpgtd(0x660f66),
}

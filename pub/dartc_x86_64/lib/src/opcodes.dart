part of '../dartc_x86_64.dart';

enum X64Condition(final int bits) {
  overflow(0),
  noOverflow(1),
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

/// Register instructions on XMM registers. The high byte of an opcode
/// with three or four is the mandatory prefix, which precedes REX.
enum Sse(final int opcode, [final int? predicate]) {
  sqrtsd(0xf20f51),
  addsd(0xf20f58),
  mulsd(0xf20f59),
  subsd(0xf20f5c),
  divsd(0xf20f5e),
  movaps(0x0f28),
  ucomisd(0x660f2e),
  cvtss2sd(0xf30f5a),
  cvtsd2ss(0xf20f5a),
  addpd(0x660f58),
  subpd(0x660f5c),
  mulpd(0x660f59),
  divpd(0x660f5e),
  addps(0x0f58),
  mulps(0x0f59),
  subps(0x0f5c),
  divps(0x0f5e),
  movmskps(0x0f50),
  movmskpd(0x660f50),
  sqrtps(0x0f51),
  sqrtpd(0x660f51),
  cvtps2pd(0x0f5a),
  cvtpd2ps(0x660f5a),
  shufps(0x0fc6),
  punpcklbw(0x660f60),
  punpcklwd(0x660f61),
  punpckldq(0x660f62),
  punpcklqdq(0x660f6c),
  xorps(0x0f57),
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
  pmullw(0x660fd5),
  pmuludq(0x660ff4),
  pand(0x660fdb),
  por(0x660feb),
  pxor(0x660fef),
  pslld(0x660ff2),
  psrld(0x660fd2),
  psrad(0x660fe2),
  cmpeqps(0x0fc2, 0),
  cmpltps(0x0fc2, 1),
  cmpleps(0x0fc2, 2),
  cmpeqsd(0xf20fc2, 0),
  cmpeqpd(0x660fc2, 0),
  cmpltpd(0x660fc2, 1),
  cmplepd(0x660fc2, 2),
  pcmpeqb(0x660f74),
  pcmpeqw(0x660f75),
  pcmpeqd(0x660f76),
  pcmpgtb(0x660f64),
  pcmpgtw(0x660f65),
  pcmpgtd(0x660f66),
  pshufb(0x660f3800),
  aesenc(0x660f38dc),
  aesenclast(0x660f38dd),
  pclmullqlqdq(0x660f3a44, 0),
  pclmulhqhqdq(0x660f3a44, 0x11),
}

extension on FloatArithmetic {
  Sse get opcode => switch (this) {
    .add => .addsd,
    .subtract => .subsd,
    .multiply => .mulsd,
    .divide => .divsd,
  };
}

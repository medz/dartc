part of '../dartc_runtime.dart';

/// The caller has checked the index against the count in the first word.
LirFunction readArgument() {
  final f = WordBuilder(argumentAt);
  final b = f.block(2);
  final [list, index] = b.parameters;
  final data = b.add(LoadWord(list, .word, 8));
  b.end = Return(b.add(LoadWord(b.advance(data, index, 8), .word)));
  return f.finish();
}

/// The default radix of int.parse on a borrowed C argument. Every accepted
/// digit advances one byte. The terminator is never crossed, including
/// inputs consisting only of a sign or prefix. On failure leave out alone.
LirFunction parseCommandInteger() {
  final f = WordBuilder(parseArgument);
  final entry = f.block(2), prefix = f.block(), range = f.block(1);
  final [source, out] = entry.parameters;
  final zero = entry.number(0), one = entry.number(1);
  ValueId byte(WordBlock b, ValueId at) => b.add(LoadWord(at, .byte));
  ValueId eq(WordBlock b, ValueId a, int n) => b.add(EqualI64(a, b.number(n)));
  final first = byte(entry, source);
  final negative = eq(entry, first, 45);
  final sign = entry.add(OrI64(negative, eq(entry, first, 43)));
  final start = entry.add(AddI64(source, sign));
  final leading = byte(entry, start);
  entry.end = Branch(eq(entry, leading, 48), prefix.edge(), range.edge([zero]));
  final second = byte(prefix, prefix.offset(start, 1));
  final lower = prefix.add(OrI64(second, prefix.number(32)));
  prefix.end = Jump(range.edge([eq(prefix, lower, 120)]));

  // The largest allowed magnitude is 2^63-1 or 2^63 for a decimal
  // input. Without an explicit radix a hexadecimal literal uses 64 bits.
  final hex = range.parameters.single;
  ValueId limit(int h, int d) =>
      range.add(SelectI64(hex, range.number(h), range.number(d)));
  final radix = limit(16, 10);
  final cutoff = limit(0xfffffffffffffff, 922337203685477580);
  final last = range.add(
    SelectI64(hex, range.number(15), range.offset(negative, 7)),
  );
  final digits = range.advance(start, hex, 2);
  final digit = f.block(3), letter = f.block(), accept = f.block(1);
  final step = f.block(), fail = f.block(), done = f.block();
  range.end = Jump(digit.edge([digits, byte(range, digits), zero]));
  final [p, code, value] = digit.parameters;
  final number = digit.offset(code, -48);
  ValueId outside(WordBlock b, ValueId n, int width) => b.add(
    OrI64(
      b.add(SignedLessI64(n, zero)),
      b.add(SignedLessI64(b.number(width - 1), n)),
    ),
  );
  digit.end = Branch(
    outside(digit, number, 10),
    letter.edge(),
    accept.edge([number]),
  );
  final alpha = letter.offset(letter.add(OrI64(code, letter.number(32))), -97);
  final valid = letter.add(SelectI64(outside(letter, alpha, 6), zero, hex));
  letter.end = Branch(
    valid,
    accept.edge([letter.offset(alpha, 10)]),
    fail.edge(),
  );

  final x = accept.parameters.single;
  final excess = accept.add(
    SelectI64(
      accept.add(EqualI64(value, cutoff)),
      accept.add(SignedLessI64(last, x)),
      accept.add(SignedLessI64(cutoff, value)),
    ),
  );
  final overflow = accept.add(
    OrI64(accept.add(SignedLessI64(value, zero)), excess),
  );
  accept.end = Branch(overflow, fail.edge(), step.edge());
  final updated = step.add(AddI64(step.add(MulI64(value, radix)), x));
  final next = step.offset(p, 1), ch = byte(step, next);
  step.end = Branch(ch, digit.edge([next, ch, updated]), done.edge());
  fail.end = Return(zero);
  final signed = done.add(
    SelectI64(negative, done.add(SubI64(zero, updated)), updated),
  );
  done.add(StoreWord(out, signed, .word));
  done.end = Return(one);
  return f.finish();
}

/// An uncaught command error reports the exception and terminates the owner.
LirFunction failCommand({required bool resources}) {
  final f = WordBuilder(commandError);
  final b = f.block(1);
  final message = b.parameters.single;
  b.add(
    CallDirect(
      (library: 'libc', name: 'write'),
      [b.number(2), b.offset(message, 8), b.add(LoadWord(message, .word))],
    ),
  );
  if (resources) b.add(CallDirect(closeResourcesAtExit, []));
  final status = b.number(1);
  b.add(CallDirect((library: 'libc', name: 'exit'), [status]));
  b.end = Return(status);
  return f.finish();
}

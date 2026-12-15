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
  final entry = f.block(2);
  final [source, out] = entry.parameters;
  final zero = entry.number(0), one = entry.number(1);
  ValueId byte(WordBlock b, ValueId at) => b.add(LoadWord(at, .byte));
  ValueId eq(WordBlock b, ValueId a, int n) => b.add(EqualI64(a, b.number(n)));
  final first = byte(entry, source);
  final negative = eq(entry, first, 45);
  final sign = entry.add(OrI64(negative, eq(entry, first, 43)));
  final start = entry.add(AddI64(source, sign));
  final range = _radix(f, entry, start, negative);
  final [digits, radix, cutoff, last] = range.parameters;
  final digit = f.block(3), letter = f.block(), accept = f.block(1);
  final step = f.block(), fail = f.block(), done = f.block();
  range.end = Jump(digit.edge([digits, byte(range, digits), zero]));
  final [p, code, value] = digit.parameters;
  final number = digit.offset(code, -48);
  // A negative offset or a negative distance to the last digit fails.
  ValueId outside(WordBlock b, ValueId n, ValueId top) =>
      b.add(SignedLessI64(b.add(OrI64(n, b.add(SubI64(top, n)))), zero));
  digit.end = Branch(
    outside(digit, number, digit.number(9)),
    letter.edge(),
    accept.edge([number]),
  );
  final alpha = letter.offset(letter.add(OrI64(code, letter.number(32))), -97);
  // Letter values start at ten. In decimal the upper offset is -1.
  final bad = outside(letter, alpha, letter.offset(radix, -11));
  letter.end = Branch(
    bad,
    fail.edge(),
    accept.edge([letter.offset(alpha, 10)]),
  );
  final x = accept.parameters.single;
  // Only a prefix equal to the quotient needs the remainder check.
  final left = accept.add(
    SelectI64(
      accept.add(EqualI64(value, cutoff)),
      accept.add(SubI64(last, x)),
      accept.add(SubI64(cutoff, value)),
    ),
  );
  final overflow = accept.add(
    SignedLessI64(accept.add(OrI64(value, left)), zero),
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

// Select the bound with the radix. A hexadecimal magnitude uses all
// 64 bits. Decimal permits one extra unit on the negative side.
WordBlock _radix(
  WordBuilder f,
  WordBlock entry,
  ValueId start,
  ValueId negative,
) {
  final prefix = f.block(),
      decimal = f.block(),
      base16 = f.block(),
      range = f.block(4);
  final leading = entry.add(LoadWord(start, .byte));
  entry.end = Branch(
    entry.add(EqualI64(leading, entry.number(48))),
    prefix.edge(),
    decimal.edge(),
  );
  final second = prefix.add(LoadWord(start, .byte, 1));
  final lower = prefix.add(OrI64(second, prefix.number(32)));
  prefix.end = Branch(
    prefix.add(EqualI64(lower, prefix.number(120))),
    base16.edge(),
    decimal.edge(),
  );
  base16.end = Jump(
    range.edge([
      base16.offset(start, 2),
      base16.number(16),
      base16.number(0xfffffffffffffff),
      base16.number(15),
    ]),
  );
  decimal.end = Jump(
    range.edge([
      start,
      decimal.number(10),
      decimal.number(922337203685477580),
      decimal.offset(negative, 7),
    ]),
  );
  return range;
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

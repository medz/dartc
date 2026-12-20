part of '../dartc_runtime.dart';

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
  final [digits, initial, radix, cutoff, last] = range.parameters;
  final digit = f.block(3), letter = f.block(), accept = f.block(1);
  final near = f.block()..cold = true;
  final check = f.block()..cold = true;
  final fail = f.block()..cold = true;
  final step = f.block(), done = f.block();
  final letters = range.offset(radix, -10);
  range.end = Jump(digit.edge([digits, initial, zero]));
  final [p, code, value] = digit.parameters;
  final number = digit.offset(code, -48);
  // An unsigned bound rejects negative offsets as well.
  digit.end = Branch(
    digit.add(UnsignedLessI64(number, digit.number(10))),
    accept.edge([number]),
    letter.edge(),
  );
  final alpha = letter.offset(letter.add(OrI64(code, letter.number(32))), -97);
  letter.end = Branch(
    letter.add(UnsignedLessI64(alpha, letters)),
    accept.edge([letter.offset(alpha, 10)]),
    fail.edge(),
  );
  final x = accept.parameters.single;
  // Only the last admissible prefix needs the remainder check.
  accept.end = Branch(
    accept.add(UnsignedLessI64(value, cutoff)),
    step.edge(),
    near.edge(),
  );
  near.end = Branch(
    near.add(EqualI64(value, cutoff)),
    check.edge(),
    fail.edge(),
  );
  check.end = Branch(
    check.add(UnsignedLessI64(last, x)),
    fail.edge(),
    step.edge(),
  );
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
      range = f.block(5);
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
  final hex = base16.offset(start, 2);
  base16.end = Jump(
    range.edge([
      hex,
      base16.add(LoadWord(hex, .byte)),
      base16.number(16),
      base16.number(0xfffffffffffffff),
      base16.number(15),
    ]),
  );
  decimal.end = Jump(
    range.edge([
      start,
      leading,
      decimal.number(10),
      decimal.number(922337203685477580),
      decimal.offset(negative, 7),
    ]),
  );
  return range;
}

const writeDiagnostic = (library: 'dartc:runtime', name: 'writeDiagnostic');
const terminateCommand = (library: 'linux', name: 'terminate');

/// An uncaught command error reports the exception and terminates the owner.
LirFunction failCommand({
  required bool resources,
  bool returnToOwner = false,
  bool linux = false,
}) {
  final f = WordBuilder(commandError);
  final b = f.block(1);
  final message = b.parameters.single;
  b.add(
    CallDirect(linux ? writeDiagnostic : (library: 'libc', name: 'write'), [
      if (!linux) b.number(2),
      b.offset(message, 8),
      b.add(LoadWord(message, .word)),
    ]),
  );
  if (resources && (!linux || returnToOwner)) {
    b.add(CallDirect(closeResourcesAtExit, []));
  }
  if (returnToOwner) {
    b.end = Return(b.number(-1));
    return f.finish();
  }
  final status = b.number(1);
  final exit = linux ? terminateCommand : (library: 'libc', name: 'exit');
  b.add(CallDirect(exit, [status]));
  b.end = Return(status);
  return f.finish();
}

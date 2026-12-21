part of '../dartc_runtime.dart';

// After scaling, the numerators have at most 17 + ceil(1076 log10(5))
// decimal digits, hence at most 86 limbs of nine digits, low limb first.
const _limbRadix = 1000000000, _limbs = 86;
const _stride = 40; // four leading limbs and one sticky digit
const _digits = (library: 'dartc:runtime', name: 'binary64Digits');

/// Renders the values needed by double.toString. Keep the decimal interval
/// exact, then choose the shortest significand inside it. This also works
/// at powers of two, at the normal/subnormal boundary and at maxFinite.
LirFunction floatingStringService(GeneralTags tags) {
  final f = WordBuilder(floatingString);
  final b = f.block(1);
  final data = b.add(StackSpace(40));
  final size = b.add(CallDirect(_digits, [b.parameters.single, data]));
  final result = _string(b, b.number(tags.narrow), size);
  b.add(CallDirect(_memcpy, [b.offset(result, _units), data, size]));
  b.end = Return(result);
  return f.finish(signature: stringSignatures[floatingString]!);
}

/// Finish conversion before allocating. The scratch space and collector
/// frames need never coexist.
LirFunction floatingDigitsService() {
  final f = WordBuilder(_digits);
  final entry = f.block(2), finite = f.block(), special = f.block();
  final nonzero = f.block(), zero = f.block(), infinity = f.block();
  final nan = f.block(), done = f.block(2);
  final [bits, data] = entry.parameters;
  final magnitude = entry.add(AndI64(bits, entry.number(0x7fffffffffffffff)));
  final limit = entry.number(0x7ff0000000000000);
  final negative = entry.add(ShiftRightI64(bits, 63));
  entry.add(StoreWord(data, entry.number(45), .byte));
  final start = entry.add(AddI64(data, negative));
  entry.end = Branch(
    entry.add(UnsignedLessI64(magnitude, limit)),
    finite.edge(),
    special.edge(),
  );
  special.end = Branch(
    special.add(EqualI64(magnitude, limit)),
    infinity.edge(),
    nan.edge(),
  );
  finite.end = Branch(magnitude, nonzero.edge(), zero.edge());

  void literal(WordBlock b, ValueId at, String text) {
    var word = 0;
    for (final (i, unit) in text.codeUnits.indexed) {
      word |= unit << (8 * i);
    }
    b.add(StoreWord(at, b.number(word), .word));
    b.end = Jump(done.edge([data, b.offset(at, text.length)]));
  }

  literal(infinity, start, 'Infinity');
  literal(nan, data, 'NaN');
  literal(zero, start, '0.0');
  final (digits, high, upper, exponent) = _interval(f, nonzero, magnitude);
  final (last, low) = _shortest(f, digits, high, upper);
  _notation(f, last, high, low, exponent, start, data, done);
  final [first, end] = done.parameters;
  final size = done.add(SubI64(end, first));
  done.end = Return(size);
  return f.finish();
}

/// Write (low, value, high) as integers times one power of ten. Subtract
/// one from the excluded upper bound, or from the included lower bound,
/// to give the interval the same open-left convention for either parity.
(WordBlock, ValueId, ValueId, ValueId) _interval(
  WordBuilder f,
  WordBlock b,
  ValueId bits,
) {
  final area = b.add(StackSpace(3 * _stride));
  final scratch = b.add(StackSpace(4 * _limbs));
  final zero = b.number(0), one = b.number(1);
  b.add(
    CallDirect(
      (library: 'libc', name: 'memset'),
      [area, zero, b.number(3 * _stride)],
    ),
  );
  final biased = b.add(ShiftRightI64(bits, 52));
  final fraction = b.add(AndI64(bits, b.number((1 << 52) - 1)));
  final implicit = b.add(SelectI64(biased, b.number(1 << 52), zero));
  final m = b.add(AddI64(fraction, implicit));
  final odd = b.add(AndI64(m, one));
  final e = b.offset(b.add(SelectI64(biased, biased, one)), -1077);
  final divide = b.add(SignedLessI64(e, zero));
  final scale = b.add(SelectI64(divide, e, zero));
  final times = b.add(SelectI64(divide, b.add(SubI64(zero, e)), e));
  final power = b.add(
    AndI64(b.add(EqualI64(fraction, zero)), b.add(SignedLessI64(one, biased))),
  );
  final centre = b.add(ShiftLeftI64(m, b.number(2)));
  final left = b.add(AddI64(b.offset(centre, -2), power));
  final right = b.offset(centre, 2);
  final middle = b.offset(area, _stride);
  final upper = b.offset(middle, _stride);
  final part = f.block(2);
  b.end = Jump(part.edge([area, zero]));
  final [base, offset] = part.parameters;
  final first = part.add(EqualI64(base, area));
  final last = part.add(EqualI64(base, upper));
  final n = part.add(
    SelectI64(first, left, part.add(SelectI64(last, right, centre))),
  );
  final adjust = part.add(SelectI64(odd, last, first));
  final (next, length) = _expand(f, part, scratch, n, times, divide);
  final adjusted = _decrement(f, next, scratch, adjust);
  // The lower bound sets a common scale. Its top three limbs contain
  // at least 19 places (or we keep everything). The upper bound is at
  // most three times as large, so one extra limb suffices.
  final drop = adjusted.offset(length, -12);
  final skip = adjusted.add(
    SelectI64(
      first,
      adjusted.add(
        SelectI64(adjusted.add(SignedLessI64(drop, zero)), zero, drop),
      ),
      offset,
    ),
  );
  final (finish, end) = _leading(f, adjusted, base, scratch, skip, length);
  final trim = f.block(1), ready = f.block();
  finish.end = Branch(
    last,
    trim.edge([finish.offset(end, -1)]),
    part.edge([finish.offset(base, _stride), skip]),
  );
  final high = trim.parameters.single;
  trim.end = Branch(
    trim.add(LoadWord(high, .byte)),
    ready.edge(),
    trim.edge([trim.offset(high, -1)]),
  );
  final index = ready.add(SubI64(high, upper));
  final omitted = ready.add(
    MulI64(ready.add(ShiftRightI64(skip, 2)), ready.number(9)),
  );
  final exp = ready.add(
    AddI64(ready.offset(index, -1), ready.add(AddI64(scale, omitted))),
  );
  return (ready, high, upper, exp);
}

WordBlock _decrement(WordBuilder f, WordBlock b, ValueId base, ValueId adjust) {
  final borrow = f.block(1), finish = f.block();
  b.end = Branch(adjust, borrow.edge([base]), finish.edge());
  final at = borrow.parameters.single;
  final limb = borrow.add(LoadWord(at, .word32));
  final less = borrow.add(
    SelectI64(limb, borrow.offset(limb, -1), borrow.number(_limbRadix - 1)),
  );
  borrow.add(StoreWord(at, less, .word32));
  borrow.end = Branch(limb, finish.edge(), borrow.edge([borrow.offset(at, 4)]));
  return finish;
}

/// Keep one digit for the discarded tail, enough to distinguish exact
/// ties. Binary64 needs at most 17 significant digits for a round trip.
(WordBlock, ValueId) _leading(
  WordBuilder f,
  WordBlock b,
  ValueId dest,
  ValueId base,
  ValueId skip,
  ValueId length,
) {
  final scan = f.block(2), tail = f.block(), begin = f.block();
  final group = f.block(2),
      write = f.block(3),
      more = f.block(),
      end = f.block();
  final zero = b.number(0), ten = b.number(10);
  b.end = Jump(scan.edge([zero, zero]));
  final [i, sticky] = scan.parameters;
  scan.end = Branch(scan.add(EqualI64(i, skip)), begin.edge(), tail.edge());
  final x = tail.add(LoadWord(tail.add(AddI64(base, i)), .word32));
  tail.end = Jump(scan.edge([tail.offset(i, 4), tail.add(OrI64(sticky, x))]));
  begin.add(StoreWord(dest, begin.add(UnsignedLessI64(zero, sticky)), .byte));
  begin.end = Jump(group.edge([skip, begin.offset(dest, 1)]));
  final [at, pos] = group.parameters;
  final value = group.add(LoadWord(group.add(AddI64(base, at)), .word32));
  group.end = Jump(write.edge([value, pos, group.number(9)]));
  final [n, p, left] = write.parameters;
  final q = write.add(UnsignedDivideI64(n, ten));
  write.add(StoreWord(p, write.add(SubProductI64(n, q, ten)), .byte));
  final next = write.offset(p, 1), remain = write.offset(left, -1);
  write.end = Branch(remain, write.edge([q, next, remain]), more.edge());
  final up = more.offset(at, 4);
  more.end = Branch(
    more.add(EqualI64(up, length)),
    end.edge(),
    group.edge([up, next]),
  );
  return (end, next);
}

/// Multiply by 2^e or 5^(-e) in groups. Each pass reduces the remaining
/// exponent. The inner loop consumes the old digits and the final carry.
(WordBlock, ValueId) _expand(
  WordBuilder f,
  WordBlock b,
  ValueId base,
  ValueId n,
  ValueId times,
  ValueId divide,
) {
  final zero = b.number(0), radix = b.number(_limbRadix);
  final small = b.add(SelectI64(divide, b.number(5), b.number(2)));
  // Both multipliers times the radix fit a signed word.
  final large = b.add(
    SelectI64(divide, b.number(6103515625), b.number(1 << 32)),
  );
  final chunk = b.add(SelectI64(divide, b.number(14), b.number(32)));
  final pass = f.block(2), digit = f.block(5), end = f.block(2);
  b.end = Jump(digit.edge([times, zero, zero, n, zero]));
  final [left, count] = pass.parameters;
  final single = pass.add(SignedLessI64(left, chunk));
  final step = pass.add(SelectI64(single, pass.number(1), chunk));
  final factor = pass.add(SelectI64(single, small, large));
  pass.end = Jump(
    digit.edge([pass.add(SubI64(left, step)), count, zero, zero, factor]),
  );
  final [remain, length, i, carry, multiplier] = digit.parameters;
  final at = digit.add(AddI64(base, i));
  final x = digit.add(
    SelectI64(
      digit.add(SignedLessI64(i, length)),
      digit.add(LoadWord(at, .word32)),
      zero,
    ),
  );
  final value = digit.add(AddI64(digit.add(MulI64(x, multiplier)), carry));
  final more = digit.add(UnsignedDivideI64(value, radix));
  final unit = digit.add(SubProductI64(value, more, radix));
  digit.add(StoreWord(at, unit, .word32));
  final next = digit.offset(i, 4);
  final again = digit.add(OrI64(more, digit.add(SignedLessI64(next, length))));
  digit.end = Branch(
    again,
    digit.edge([remain, length, next, more, multiplier]),
    end.edge([remain, next]),
  );
  final done = f.block();
  end.end = Branch(
    end.parameters.first,
    pass.edge(end.parameters),
    done.edge(),
  );
  return (done, end.parameters.last);
}

/// The highest decimal place at which the bounds differ is the last
/// significant digit we need. Choose the nearest digit inside the interval,
/// breaking exact ties toward the even digit.
(WordBlock, ValueId) _shortest(
  WordBuilder f,
  WordBlock b,
  ValueId high,
  ValueId upper,
) {
  final scan = f.block(1), choice = f.block(), inspect = f.block();
  final ties = f.block(1), check = f.block(), rounded = f.block(1);
  final zero = b.number(0), one = b.number(1);
  b.end = Jump(scan.edge([high]));
  final at = scan.parameters.single;
  final lower = scan.add(LoadWord(at, .byte, -2 * _stride));
  final higher = scan.add(LoadWord(at, .byte));
  final next = scan.offset(at, -1);
  scan.end = Branch(
    scan.add(EqualI64(lower, higher)),
    scan.edge([next]),
    choice.edge(),
  );
  final middle = choice.add(LoadWord(at, .byte, -_stride));
  choice.end = Branch(
    choice.add(EqualI64(at, upper)),
    rounded.edge([zero]),
    inspect.edge(),
  );
  final digit = inspect.add(LoadWord(next, .byte, -_stride));
  final five = inspect.number(5);
  inspect.end = Branch(
    inspect.add(EqualI64(digit, five)),
    ties.edge([next]),
    rounded.edge([inspect.add(SignedLessI64(five, digit))]),
  );
  final further = ties.parameters.single;
  ties.end = Branch(
    ties.add(EqualI64(further, upper)),
    rounded.edge([ties.add(AndI64(middle, one))]),
    check.edge(),
  );
  final previous = check.offset(further, -1);
  check.end = Branch(
    check.add(LoadWord(previous, .byte, -_stride)),
    rounded.edge([one]),
    ties.edge([previous]),
  );
  final near = rounded.add(AddI64(middle, rounded.parameters.single));
  final valid = rounded.add(
    SelectI64(
      rounded.add(SignedLessI64(lower, near)),
      near,
      rounded.offset(lower, 1),
    ),
  );
  final result = rounded.add(
    SelectI64(rounded.add(SignedLessI64(valid, higher)), valid, higher),
  );
  rounded.add(StoreWord(at, result, .byte));
  return (rounded, at);
}

/// Write in fixed notation for decimal exponents -6 through 20, and
/// otherwise put the decimal point after one digit and write an exponent.
void _notation(
  WordBuilder f,
  WordBlock b,
  ValueId high,
  ValueId low,
  ValueId exponent,
  ValueId start,
  ValueId data,
  WordBlock done,
) {
  final zero = b.number(0);
  final scientific = b.add(
    OrI64(
      b.add(SignedLessI64(exponent, b.number(-6))),
      b.add(SignedLessI64(b.number(20), exponent)),
    ),
  );
  final point = b.add(SelectI64(scientific, zero, exponent));
  final first = b.add(
    SelectI64(b.add(SignedLessI64(point, zero)), zero, point),
  );
  final bottom = b.add(SubI64(point, b.add(SubI64(high, low))));
  final last = b.add(
    SelectI64(
      b.add(OrI64(scientific, b.add(SignedLessI64(bottom, zero)))),
      bottom,
      b.number(-1),
    ),
  );
  final loop = f.block(2),
      emit = f.block(1),
      dot = f.block(),
      digit = f.block();
  final write = f.block(1), end = f.block(), suffix = f.block();
  b.end = Jump(loop.edge([first, start]));
  final [place, pos] = loop.parameters;
  loop.end = Branch(
    loop.add(EqualI64(place, loop.number(-1))),
    dot.edge(),
    emit.edge([pos]),
  );
  dot.add(StoreWord(pos, dot.number(46), .byte));
  dot.end = Jump(emit.edge([dot.offset(pos, 1)]));
  final outside = emit.add(
    OrI64(
      emit.add(SignedLessI64(point, place)),
      emit.add(SignedLessI64(place, bottom)),
    ),
  );
  emit.end = Branch(outside, write.edge([zero]), digit.edge());
  final address = digit.add(AddI64(high, digit.add(SubI64(place, point))));
  digit.end = Jump(write.edge([digit.add(LoadWord(address, .byte))]));
  final cursor = emit.parameters.single;
  write.add(
    StoreWord(cursor, write.offset(write.parameters.single, 48), .byte),
  );
  final next = write.offset(cursor, 1);
  write.end = Branch(
    write.add(EqualI64(place, last)),
    end.edge(),
    loop.edge([write.offset(place, -1), next]),
  );
  end.end = Branch(scientific, suffix.edge(), done.edge([data, next]));
  _exponent(f, suffix, exponent, data, next, done);
}

void _exponent(
  WordBuilder f,
  WordBlock suffix,
  ValueId exponent,
  ValueId data,
  ValueId next,
  WordBlock done,
) {
  final zero = suffix.number(0);
  suffix.add(StoreWord(next, suffix.number(101), .byte));
  final negative = suffix.add(SignedLessI64(exponent, zero));
  final sign = suffix.add(
    SelectI64(negative, suffix.number(45), suffix.number(43)),
  );
  suffix.add(StoreWord(next, sign, .byte, 1));
  final magnitude = suffix.add(
    SelectI64(negative, suffix.add(SubI64(zero, exponent)), exponent),
  );
  final limit = suffix.offset(data, 40);
  final finish = decimalDigits(f, suffix, magnitude, limit, narrow: true);
  final source = finish.parameters.single;
  final count = finish.add(SubI64(limit, source));
  final dest = finish.offset(next, 2);
  finish.add(CallDirect(_memcpy, [dest, source, count]));
  finish.end = Jump(done.edge([data, finish.add(AddI64(dest, count))]));
}

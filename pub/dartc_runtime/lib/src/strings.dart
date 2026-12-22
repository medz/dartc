part of '../dartc_runtime.dart';

const _memcpy = (library: 'libc', name: 'memcpy');
final _units = heapFormat.payload, _size = heapFormat.count;
const _allocated = CallSignature(returnsReference: true);

/// A String in read-only data: the layout of a heap String with zeroed
/// collector state, which the collector never visits outside its arena.
Uint8List stringConstant(String text, int tag) {
  final units = text.codeUnits;
  final wide = units.any((u) => u > 0xff);
  final size = units.length << (wide ? 1 : 0);
  final data = ByteData(_units + (size + 7 & -8))
    ..setUint32(0, tag, .little)
    ..setUint64(_size, size, .little);
  for (final (i, u) in units.indexed) {
    if (wide) {
      data.setUint16(_units + 2 * i, u, .little);
    } else {
      data.setUint8(_units + i, u);
    }
  }
  return data.buffer.asUint8List();
}

/// A slice can contain only Latin-1 units even when its source was wide.
/// Without slices, different widths already establish inequality.
LirFunction stringEqualsService({int? wideTag}) {
  final f = WordBuilder(stringEquals);
  final entry = f.block(2), check = f.block(), loop = f.block(1);
  final body = f.block(), yes = f.block(), no = f.block();
  final [a, b] = entry.parameters;
  entry.end = Branch(entry.add(EqualI64(a, b)), yes.edge(), check.edge());
  final size = check.add(LoadWord(a, .word, _size));
  final tag = check.add(LoadWord(a, .word32));
  final different = check.add(XorI64(tag, check.add(LoadWord(b, .word32))));
  final other = check.add(LoadWord(b, .word, _size));
  final unequal = check.add(XorI64(size, other));
  final start = loop.edge([check.number(0)]);
  if (wideTag == null) {
    check.end = Branch(check.add(OrI64(different, unequal)), no.edge(), start);
  } else {
    final same = f.block(), choose = f.block(), widths = f.block(4);
    check.end = Branch(different, choose.edge(), same.edge());
    same.end = Branch(unequal, no.edge(), start);
    choose.end = Branch(
      choose.add(EqualI64(tag, choose.number(wideTag))),
      widths.edge([a, size, b, other]),
      widths.edge([b, other, a, size]),
    );
    _differentWidths(f, widths, yes, no);
  }
  // Unused bytes of the last word are zero in every String.
  final i = loop.parameters.single;
  loop.end = Branch(loop.add(SignedLessI64(i, size)), body.edge(), yes.edge());
  final x = body.add(LoadWord(body.add(AddI64(a, i)), .word, _units));
  final y = body.add(LoadWord(body.add(AddI64(b, i)), .word, _units));
  body.end = Branch(
    body.add(XorI64(x, y)),
    no.edge(),
    loop.edge([body.offset(i, 8)]),
  );
  yes.end = Return(yes.number(1));
  no.end = Return(no.number(0));
  return f.finish(signature: stringSignatures[stringEquals]!);
}

void _differentWidths(
  WordBuilder f,
  WordBlock widths,
  WordBlock yes,
  WordBlock no,
) {
  final [wide, bytes, narrow, count] = widths.parameters;
  final loop = f.block(1), unit = f.block();
  widths.end = Branch(
    widths.add(EqualI64(bytes, widths.add(AddI64(count, count)))),
    loop.edge([widths.number(0)]),
    no.edge(),
  );
  final i = loop.parameters.single;
  loop.end = Branch(loop.add(SignedLessI64(i, count)), unit.edge(), yes.edge());
  final a = unit.add(AddI64(wide, unit.add(AddI64(i, i))));
  final b = unit.add(AddI64(narrow, i));
  final x = unit.add(LoadWord(a, .half, _units));
  final y = unit.add(LoadWord(b, .byte, _units));
  unit.end = Branch(
    unit.add(XorI64(x, y)),
    no.edge(),
    loop.edge([unit.offset(i, 1)]),
  );
}

/// The caller established 0 <= start <= end <= length. A full slice
/// already owns exactly its payload. No proper slice retains its source.
LirFunction sliceStringService(GeneralTags tags, {required bool parallel}) {
  final f = WordBuilder(sliceString);
  final b = f.block(3), whole = f.block(), copy = f.block();
  final [text, start, end] = b.parameters;
  final tag = b.add(LoadWord(text, heapFormat.tagWidth));
  final wide = b.add(EqualI64(tag, b.number(tags.wide)));
  final size = b.add(ShiftLeftI64(b.add(SubI64(end, start)), wide));
  b.end = Branch(
    b.add(EqualI64(size, b.add(LoadWord(text, .word, _size)))),
    whole.edge(),
    copy.edge(),
  );
  whole.end = Return(text);
  final result = _string(copy, tag, size);
  // Derive the payload addresses after the collecting call. The owner
  // lends only disjoint bytes to workers and cannot collect until join.
  final offset = copy.add(ShiftLeftI64(start, wide));
  final from = copy.add(AddI64(copy.offset(text, _units), offset));
  copy.add(
    CallDirect(parallel ? moveMemory : _memcpy, [
      copy.offset(result, _units),
      from,
      size,
    ]),
  );
  copy.end = Return(result);
  return f.finish(signature: stringSignatures[sliceString]!);
}

/// The decimal digits of an int, formatted in this frame and then copied.
LirFunction integerStringService(GeneralTags tags) {
  final f = WordBuilder(integerString);
  final entry = f.block(1);
  final end = entry.offset(
    entry.add(StackSpace(maxDecimalBytes)),
    maxDecimalBytes,
  );
  final finish = decimalDigits(f, entry, entry.parameters.single, end);
  final first = finish.parameters.single;
  final size = finish.add(SubI64(end, first));
  final text = _string(finish, finish.number(tags.narrow), size);
  finish.add(CallDirect(_memcpy, [finish.offset(text, _units), first, size]));
  finish.end = Return(text);
  return f.finish(signature: stringSignatures[integerString]!);
}

ValueId _string(WordBlock b, ValueId tag, ValueId size) => b.add(
  CallDirect(
    allocateString,
    [tag, size],
    signature: _allocated,
    collects: true,
  ),
);

/// Copies all of a String into a String being built, from byte `at` on.
/// Only a narrow String can go into a wide one with a different width.
/// Returns how many bytes it wrote.
LirFunction copyStringService(GeneralTags tags) {
  final f = WordBuilder(copyString);
  final entry = f.block(3), same = f.block(), widen = f.block();
  final loop = f.block(1), unit = f.block(), widened = f.block();
  final done = f.block(1);
  final [to, at, from] = entry.parameters;
  final wide = entry.add(
    EqualI64(entry.add(LoadWord(to, .word32)), entry.number(tags.wide)),
  );
  final size = entry.add(LoadWord(from, .word, _size));
  final source = entry.offset(from, _units);
  final start = entry.add(AddI64(entry.offset(to, _units), at));
  final narrow = entry.add(
    EqualI64(entry.add(LoadWord(from, .word32)), entry.number(tags.narrow)),
  );
  entry.end = Branch(
    entry.add(AndI64(wide, narrow)),
    widen.edge(),
    same.edge(),
  );
  final large = _copyShort(f, same, start, source, size, done.edge([size]));
  large.add(CallDirect(_memcpy, [start, source, size]));
  large.end = Jump(done.edge([size]));
  widen.end = Jump(loop.edge([widen.number(0)]));
  final i = loop.parameters.single;
  loop.end = Branch(
    loop.add(SignedLessI64(i, size)),
    unit.edge(),
    widened.edge(),
  );
  widened.end = Jump(done.edge([widened.add(AddI64(size, size))]));
  final byte = unit.add(LoadWord(unit.add(AddI64(source, i)), .byte));
  final target = unit.add(AddI64(start, unit.add(AddI64(i, i))));
  unit.add(StoreWord(target, byte, .half));
  unit.end = Jump(loop.edge([unit.offset(i, 1)]));
  done.end = Return(done.parameters.single);
  return f.finish(signature: stringSignatures[copyString]!);
}

/// The text of `count` Strings, whose addresses are in the words at `parts`.
/// The caller keeps them alive. The result is wide if any of them is.
LirFunction joinStringsService(GeneralTags tags) {
  final f = WordBuilder(joinStrings), entry = f.block(2);
  final measure = f.block(3), add = f.block(), measured = f.block();
  final copy = f.block(2), done = f.block();
  final [parts, count] = entry.parameters;
  final zero = entry.number(0);
  final end = entry.advance(parts, count, 8);
  entry.end = Jump(measure.edge([parts, zero, zero]));

  final [at, units, wide] = measure.parameters;
  measure.end = Branch(
    measure.add(EqualI64(at, end)),
    measured.edge(),
    add.edge(),
  );
  final part = add.read(at, 0);
  final isWide = add.add(
    EqualI64(add.add(LoadWord(part, .word32)), add.number(tags.wide)),
  );
  final length = add.add(
    ShiftRightByI64(
      add.add(LoadWord(part, .word, _size)),
      isWide,
      signed: false,
    ),
  );
  add.end = Jump(
    measure.edge([
      add.offset(at, 8),
      add.add(AddI64(units, length)),
      add.add(OrI64(wide, isWide)),
    ]),
  );

  final tag = measured.add(
    SelectI64(wide, measured.number(tags.wide), measured.number(tags.narrow)),
  );
  final size = measured.add(ShiftLeftI64(units, wide));
  final text = _string(measured, tag, size);
  measured.end = Jump(copy.edge([parts, measured.offset(text, _units)]));
  final [from, to] = copy.parameters;
  final source = copy.read(from, 0);
  final narrow = f.block(), widen = f.block(), copied = f.block(1);
  copy.end = Branch(wide, widen.edge(), narrow.edge());
  final bytes = narrow.add(LoadWord(source, .word, _size));
  final large = _copyShort(
    f,
    narrow,
    to,
    narrow.offset(source, _units),
    bytes,
    copied.edge([bytes]),
  );
  large.add(CallDirect(_memcpy, [to, large.offset(source, _units), bytes]));
  large.end = Jump(copied.edge([bytes]));
  final written = widen.add(
    CallDirect(copyString, [
      text,
      widen.add(SubI64(to, widen.offset(text, _units))),
      source,
    ], signature: stringSignatures[copyString]!),
  );
  widen.end = Jump(copied.edge([written]));
  final next = copied.offset(from, 8);
  copied.end = Branch(
    copied.add(EqualI64(next, end)),
    done.edge(),
    copy.edge([next, copied.add(AddI64(to, copied.parameters.single))]),
  );
  done.end = Return(text);
  return f.finish(signature: stringSignatures[joinStrings]!);
}

/// Copies at most 16 bytes without a call, and goes on in the block that it
/// returns for more. Two accesses, which may overlap, cover each size from
/// their width to twice it.
WordBlock _copyShort(
  WordBuilder f,
  WordBlock start,
  ValueId to,
  ValueId from,
  ValueId size,
  Edge done,
) {
  final large = f.block();
  var next = f.block();
  start.end = Branch(
    start.add(UnsignedLessI64(start.number(16), size)),
    large.edge(),
    next.edge(),
  );
  for (final width in [
    AccessWidth.word,
    AccessWidth.word32,
    AccessWidth.byte,
  ]) {
    final fits = f.block(), below = f.block();
    next.end = Branch(
      next.add(UnsignedLessI64(size, next.number(width.bytes))),
      below.edge(),
      fits.edge(),
    );
    final last = fits.offset(size, -width.bytes);
    final tail = fits.add(AddI64(from, last));
    final (first, second) = (
      fits.add(LoadWord(from, width)),
      fits.add(LoadWord(tail, width)),
    );
    if (width == .byte) {
      // Three bytes also have one in the middle.
      final middle = fits.add(ShiftRightI64(size, 1));
      final unit = fits.add(LoadWord(fits.add(AddI64(from, middle)), width));
      fits.add(StoreWord(fits.add(AddI64(to, middle)), unit, width));
    }
    fits.add(StoreWord(to, first, width));
    fits.add(StoreWord(fits.add(AddI64(to, last)), second, width));
    fits.end = Jump(done);
    next = below;
  }
  next.end = Jump(done);
  return large;
}

/// A narrow ASCII String is its own UTF-8. Otherwise encode a copy, with
/// U+FFFD for each unpaired surrogate.
LirFunction stringUtf8Service(GeneralTags tags) {
  final f = WordBuilder(stringUtf8);
  final entry = f.block(1), count = f.block(2), measure = f.block();
  final counted = f.block(), same = f.block(), copy = f.block();
  final encode = f.block(2), write = f.block(), finished = f.block();
  final text = entry.parameters.single;
  final wide = entry.add(
    EqualI64(entry.add(LoadWord(text, .word32)), entry.number(tags.wide)),
  );
  final size = entry.add(LoadWord(text, .word, _size));
  final length = entry.add(
    SelectI64(wide, entry.add(ShiftRightI64(size, 1)), size),
  );
  final zero = entry.number(0);
  entry.end = Jump(count.edge([zero, zero]));
  final [i, bytes] = count.parameters;
  count.end = Branch(
    count.add(SignedLessI64(i, length)),
    measure.edge(),
    counted.edge(),
  );
  final (point, next) = _codePoint(f, measure, text, i, length, wide);
  point.end = Jump(
    count.edge([next.$2, point.add(AddI64(bytes, _utf8Size(point, next.$1)))]),
  );
  counted.end = Branch(
    counted.add(OrI64(wide, counted.add(XorI64(bytes, length)))),
    copy.edge(),
    same.edge(),
  );
  same.end = Return(text);
  final out = _string(copy, copy.number(tags.narrow), bytes);
  copy.end = Jump(encode.edge([zero, copy.offset(out, _units)]));
  final [j, at] = encode.parameters;
  encode.end = Branch(
    encode.add(SignedLessI64(j, length)),
    write.edge(),
    finished.edge(),
  );
  final (unit, read) = _codePoint(f, write, text, j, length, wide);
  final written = _writeUtf8(f, unit, read.$1, at);
  written.end = Jump(encode.edge([read.$2, written.parameters.single]));
  finished.end = Return(out);
  return f.finish(signature: stringSignatures[stringUtf8]!);
}

/// The code point at unit [i] and the index after it.
(WordBlock, (ValueId, ValueId)) _codePoint(
  WordBuilder f,
  WordBlock b,
  ValueId text,
  ValueId i,
  ValueId length,
  ValueId wide,
) {
  final narrow = f.block(), unit = f.block(), plain = f.block();
  final high = f.block(), peek = f.block(), pair = f.block();
  final lone = f.block(), join = f.block(2);
  final base = b.offset(text, _units);
  b.end = Branch(wide, unit.edge(), narrow.edge());
  final after = narrow.offset(i, 1);
  final byte = narrow.add(LoadWord(narrow.add(AddI64(base, i)), .byte));
  narrow.end = Jump(join.edge([byte, after]));
  final address = unit.add(AddI64(base, unit.add(AddI64(i, i))));
  final u = unit.add(LoadWord(address, .half));
  ValueId matches(WordBlock b, ValueId v, int mask, int bits) =>
      b.add(EqualI64(b.add(AndI64(v, b.number(mask))), b.number(bits)));
  unit.end = Branch(
    matches(unit, u, 0xfc00, 0xd800),
    high.edge(),
    plain.edge(),
  );
  final replaced = plain.add(
    SelectI64(matches(plain, u, 0xf800, 0xd800), plain.number(0xfffd), u),
  );
  plain.end = Jump(join.edge([replaced, plain.offset(i, 1)]));
  final more = high.add(SignedLessI64(high.offset(i, 1), length));
  high.end = Branch(more, peek.edge(), lone.edge());
  final low = peek.add(LoadWord(address, .half, 2));
  peek.end = Branch(
    matches(peek, low, 0xfc00, 0xdc00),
    pair.edge(),
    lone.edge(),
  );
  final top = pair.add(ShiftLeftI64(pair.offset(u, -0xd800), pair.number(10)));
  final point = pair.add(AddI64(top, pair.offset(low, 0x10000 - 0xdc00)));
  pair.end = Jump(join.edge([point, pair.offset(i, 2)]));
  lone.end = Jump(join.edge([lone.number(0xfffd), lone.offset(i, 1)]));
  return (join, (join.parameters.first, join.parameters.last));
}

ValueId _utf8Size(WordBlock b, ValueId point) {
  ValueId above(int limit) => b.add(UnsignedLessI64(b.number(limit), point));
  return b.add(
    AddI64(
      b.add(AddI64(b.offset(above(0x7f), 1), above(0x7ff))),
      above(0xffff),
    ),
  );
}

/// Writes one code point at [at]. The continuation takes the next address.
WordBlock _writeUtf8(WordBuilder f, WordBlock b, ValueId point, ValueId at) {
  final end = f.block(1);
  var block = b;
  for (final (bytes, limit) in [(1, 0x80), (2, 0x800), (3, 0x10000), (4, 0)]) {
    final store = bytes == 4 ? block : f.block();
    if (bytes != 4) {
      final rest = f.block();
      final fits = block.add(UnsignedLessI64(point, block.number(limit)));
      block.end = Branch(fits, store.edge(), rest.edge());
      block = rest;
    }
    for (var k = 0; k < bytes; k++) {
      final shift = 6 * (bytes - 1 - k);
      final part = shift == 0 ? point : store.add(ShiftRightI64(point, shift));
      final ValueId value;
      if (bytes == 1) {
        value = point;
      } else if (k == 0) {
        final lead = const [0, 0, 0xc0, 0xe0, 0xf0][bytes];
        value = store.add(OrI64(part, store.number(lead)));
      } else {
        value = store.add(
          OrI64(
            store.add(AndI64(part, store.number(0x3f))),
            store.number(0x80),
          ),
        );
      }
      store.add(StoreWord(at, value, .byte, k));
    }
    store.end = Jump(end.edge([store.offset(at, bytes)]));
  }
  return end;
}

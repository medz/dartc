part of '../dartc_runtime.dart';

const _memcpy = Declaration(library: 'libc', name: 'memcpy');
final _units = heapFormat.payload, _size = heapFormat.count;
final _hash = heapFormat.offsetOf(0);

/// A part of more bytes than this is copied by a call, which then takes less
/// time than a loop over its words.
const _called = 64;
const _allocated = CallSignature(returnsReference: true);

/// A String in read-only data: the layout of a heap String with zeroed
/// collector state, which the collector never visits outside its arena.
Uint8List stringConstant(String text, int tag) {
  final units = text.codeUnits;
  final wide = units.any((u) => u > 0xff);
  final size = units.length << (wide ? 1 : 0);
  final data = ByteData(_units + (size + 7 & -8))
    ..setUint32(0, tag, .little)
    ..setUint64(_hash, _hashOf(units, wide ? 2 : 1), .little)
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

/// The hash that `String.hashCode` finds in the core library. It takes the
/// units eight bytes at a time, with zeros after the last.
int _hashOf(List<int> units, int width) {
  final bits = 8 * width, perWord = 8 ~/ width;
  var hash = units.length * width;
  for (var at = 0; at < units.length; at += perWord) {
    var word = 0;
    for (final (i, unit) in units.skip(at).take(perWord).indexed) {
      word |= unit << bits * i;
    }
    final product = (hash ^ word) * -0x61c8864680b583eb;
    hash = product ^ product >>> 32;
  }
  return hash & 0x3fffffff | 0x40000000;
}

ValueId _string(WordBlock b, ValueId tag, ValueId size) => b.add(
  CallDirect(allocateUnset, [tag, size], signature: _allocated, collects: true),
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
  final first = measured.offset(text, _units);
  final done = f.block(), widen = f.block(2);
  final last = measured.add(AddI64(first, size));
  measured.end = Branch(
    wide,
    widen.edge([parts, zero]),
    _joinNarrow(f, parts, done.edge()).edge([end, last]),
  );
  final [from, to] = widen.parameters;
  final written = widen.add(
    CallDirect(copyString, [
      text,
      to,
      widen.read(from, 0),
    ], signature: stringSignatures[copyString]!),
  );
  final next = widen.offset(from, 8);
  widen.end = Branch(
    widen.add(EqualI64(next, end)),
    done.edge(),
    widen.edge([next, widen.add(AddI64(to, written))]),
  );
  // The first part of narrow ones can have covered it.
  done.add(StoreWord(text, size, .word, _size));
  done.end = Return(text);
  return f.finish(signature: stringSignatures[joinStrings]!);
}

/// Copies narrow Strings, whose addresses are in the table at [parts], from the
/// last one to the first. The block that it returns takes where the ones that
/// are left end in the table and in the text.
///
/// A word that ends with a part covers up to eight units. What it has before
/// them is there to be read, as each String has a header, and the part before
/// writes over it, or whoever made the text over its size. The words before
/// that one are copied from the first on.
WordBlock _joinNarrow(WordBuilder f, ValueId parts, Edge done) {
  final copy = f.block(2), more = f.block(), words = f.block(2);
  final large = f.block(), short = f.block(), copied = f.block();
  final [end, to] = copy.parameters;
  final at = copy.offset(end, -8), source = copy.read(at, 0);
  final size = copy.add(LoadWord(source, .word, _size));
  final start = copy.add(SubI64(to, size));
  copy.end = Branch(
    copy.add(UnsignedLessI64(copy.number(8), size)),
    more.edge(),
    short.edge(),
  );
  final units = more.offset(source, _units);
  more.end = Branch(
    more.add(UnsignedLessI64(more.number(_called), size)),
    large.edge(),
    words.edge([units, start]),
  );
  large.add(CallDirect(_memcpy, [start, units, size]));
  large.end = Jump(copied.edge());
  final [from, target] = words.parameters;
  words.add(StoreWord(target, words.add(LoadWord(from, .word)), .word));
  final next = words.offset(target, 8);
  words.end = Branch(
    words.add(UnsignedLessI64(next, words.offset(to, -8))),
    words.edge([words.offset(from, 8), next]),
    short.edge(),
  );
  final tail = short.add(AddI64(source, size));
  final word = short.add(LoadWord(tail, .word, _units - 8));
  short.add(StoreWord(short.offset(to, -8), word, .word));
  short.end = Jump(copied.edge());
  copied.end = Branch(
    copied.add(EqualI64(at, parts)),
    done,
    copy.edge([at, start]),
  );
  return copy;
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

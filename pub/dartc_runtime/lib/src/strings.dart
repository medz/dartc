part of '../dartc_runtime.dart';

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
    ..setUint8(hashedPlace, 1)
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
  CallDirect(allocateUnset, [size, tag], signature: _allocated, collects: true),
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
  final wide = entry.equal(entry.load(to, .word32), entry.number(tags.wide));
  final size = entry.read(from, _size);
  final source = entry.offset(from, _units);
  final start = entry.sum(entry.offset(to, _units), at);
  final narrow = entry.equal(
    entry.load(from, .word32),
    entry.number(tags.narrow),
  );
  entry.branch(entry.both(wide, narrow), widen, same);
  final large = _copyShort(f, same, start, source, size, done.edge([size]));
  large.call(moveBytes, [start, source, size]);
  large.jump(done, [size]);
  widen.jump(loop, [widen.number(0)]);
  final i = loop.parameters.single;
  loop.branch(loop.less(i, size), unit, widened);
  widened.jump(done, [widened.sum(size, size)]);
  final byte = unit.load(unit.sum(source, i), .byte);
  final target = unit.sum(start, unit.sum(i, i));
  unit.store(target, byte, .half);
  unit.jump(loop, [unit.offset(i, 1)]);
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
  entry.jump(measure, [parts, zero, zero]);

  final [at, units, wide] = measure.parameters;
  measure.branch(measure.equal(at, end), measured, add);
  final part = add.read(at, 0);
  final isWide = add.equal(add.load(part, .word32), add.number(tags.wide));
  final length = add.add(
    ShiftRightByI64(add.read(part, _size), isWide, signed: false),
  );
  add.jump(measure, [
    add.offset(at, 8),
    add.sum(units, length),
    add.either(wide, isWide),
  ]);

  final tag = measured.choose(
    wide,
    measured.number(tags.wide),
    measured.number(tags.narrow),
  );
  final size = measured.shiftedLeft(units, wide);
  final text = _string(measured, tag, size);
  final first = measured.offset(text, _units);
  final done = f.block(), widen = f.block(2);
  final last = measured.sum(first, size);
  measured.fork(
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
  widen.fork(
    widen.equal(next, end),
    done.edge(),
    widen.edge([next, widen.sum(to, written)]),
  );
  // The first part of narrow ones can have covered it.
  done.write(text, _size, size);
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
  final size = copy.read(source, _size);
  final start = copy.minus(to, size);
  copy.branch(copy.below(copy.number(8), size), more, short);
  final units = more.offset(source, _units);
  more.fork(
    more.below(more.number(_called), size),
    large.edge(),
    words.edge([units, start]),
  );
  large.call(moveBytes, [start, units, size]);
  large.jump(copied);
  final [from, target] = words.parameters;
  words.write(target, 0, words.read(from, 0));
  final next = words.offset(target, 8);
  words.fork(
    words.below(next, words.offset(to, -8)),
    words.edge([words.offset(from, 8), next]),
    short.edge(),
  );
  final tail = short.sum(source, size);
  final word = short.read(tail, _units - 8);
  short.write(short.offset(to, -8), 0, word);
  short.jump(copied);
  copied.fork(copied.equal(at, parts), done, copy.edge([at, start]));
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
  start.branch(start.below(start.number(16), size), large, next);
  for (final width in [
    AccessWidth.word,
    AccessWidth.word32,
    AccessWidth.byte,
  ]) {
    final fits = f.block(), below = f.block();
    next.branch(next.below(size, next.number(width.bytes)), below, fits);
    final last = fits.offset(size, -width.bytes);
    final tail = fits.sum(from, last);
    final (first, second) = (fits.load(from, width), fits.load(tail, width));
    if (width == .byte) {
      // Three bytes also have one in the middle.
      final middle = fits.shiftedRight(size, 1);
      final unit = fits.load(fits.sum(from, middle), width);
      fits.store(fits.sum(to, middle), unit, width);
    }
    fits.store(to, first, width);
    fits.store(fits.sum(to, last), second, width);
    fits.end = Jump(done);
    next = below;
  }
  next.end = Jump(done);
  return large;
}

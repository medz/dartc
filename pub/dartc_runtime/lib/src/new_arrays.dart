part of '../dartc_runtime.dart';

/// An inline object is ready to scan as soon as its caller receives it.
/// Only the tag and element count cross the call. The service [id] does what
/// [like] tells.
LirFunction _array(
  PageServices pages,
  Declaration id, {
  required Declaration like,
  required bool alone,
  required bool shared,
  required HeapPlan plan,
}) {
  final f = WordBuilder(id);
  final entry = f.block(2);
  final [length, tag] = entry.parameters;
  final (fits, bytes) = _arrayBytes(
    f,
    entry,
    length,
    like == allocateReferences ? 8 : 1,
  );
  if (like != allocateUnset && !alone) {
    if (shared) {
      final result = CallDirect(
        _allocateCleared,
        [bytes, tag, length],
        collects: true,
        signature: _returnsReference,
      );
      fits.end = Return(fits.add(result));
    } else {
      _returnCleared(f, fits, tag, length, bytes, plan);
    }
    return f.finish(signature: _returnsReference);
  }
  final WordBlock b;
  final ValueId result;
  if (alone) {
    // Every older allocation is dead. No caller can observe a cursor,
    // a grant number or a high water mark between these requests.
    (b, result) = _Arena(
      f,
      fits,
      pages,
      _reserve,
      handsOn: plan.handsOn,
    ).base();
    b.write(result, 0, tag);
  } else {
    if (plan._bumps) {
      b = f.block();
      _makeAtOnce(f, fits, b, tag, length, bytes, cleared: false);
    } else {
      b = fits;
    }
    result = b.add(_allocation(tag, bytes));
  }
  if (like == allocateUnset) {
    _endUnset(b, result, length, bytes);
  } else {
    _clearPayload(b, result, bytes);
    b.write(result, heapFormat.count, length);
    b.end = Return(result);
  }
  return f.finish(signature: _returnsReference);
}

/// Returns an array that the grant in use has room for, or the one put aside,
/// without a frame. Goes on with [rest] otherwise, or if more is to be cleared
/// than takes a call.
void _makeAtOnce(
  WordBuilder f,
  WordBlock b,
  WordBlock rest,
  ValueId tag,
  ValueId length,
  ValueId bytes, {
  required bool cleared,
  bool aside = false,
}) {
  if (cleared) {
    final small = f.block();
    b.branch(b.less(b.number(_few), bytes), rest, small);
    b = small;
  }
  final usual = f.block();
  final grant = b.offset(b.data(heapState), aside ? _aside - _cursor : 0);
  final object = _claim(b, usual, rest, grant, bytes).$1;
  usual.write(object, 0, tag);
  if (!cleared) return _endUnset(usual, object, length, bytes);
  final last = usual.offset(usual.sum(object, bytes), -8);
  final zero = usual.number(0);
  usual.write(last, 0, zero);
  // Two at a time, of which the second one can be the last again.
  final words = f.block(1), done = f.block();
  usual.jump(words, [usual.offset(object, heapFormat.offsetOf(0))]);
  final at = words.parameters.single, next = words.offset(at, 16);
  words.write(at, 0, zero);
  words.write(at, 8, zero);
  words.fork(words.less(next, last), words.edge([next]), done.edge());
  done.write(object, heapFormat.count, length);
  done.end = Return(object);
}

/// Returns an array whose caller fills the payload. Equality also reads the
/// padding at the end of the last word. For an empty String this is the count.
void _endUnset(WordBlock b, ValueId result, ValueId length, ValueId bytes) {
  final zero = b.number(0);
  b.write(result, heapFormat.offsetOf(0), zero);
  b.write(b.sum(result, bytes), -8, zero);
  b.write(result, heapFormat.count, length);
  b.end = Return(result);
}

CallDirect _allocation(ValueId tag, ValueId bytes) => CallDirect(
  allocateObject,
  [bytes, tag],
  collects: true,
  signature: _returnsReference,
);

LirFunction _cleared(HeapPlan plan) {
  final f = WordBuilder(_allocateCleared);
  final entry = f.block(3);
  final [bytes, tag, length] = entry.parameters;
  _returnCleared(f, entry, tag, length, bytes, plan);
  return f.finish(signature: _returnsReference);
}

/// Returns a new array whose elements are zero. Only what an earlier object may
/// have used needs to be cleared.
void _returnCleared(
  WordBuilder f,
  WordBlock b,
  ValueId tag,
  ValueId length,
  ValueId bytes,
  HeapPlan plan,
) {
  if (plan._bumps) {
    final rest = f.block();
    _makeAtOnce(f, b, rest, tag, length, bytes, cleared: true);
    b = rest;
  }
  final heap = plan.indexed ? b.data(heapState) : null;
  if (heap != null) b.write(heap, _added, b.number(-1 >>> 1));
  final result = b.add(_allocation(tag, bytes));
  var used = bytes;
  if (heap != null) {
    final fresh = b.distance(result, b.read(heap, _added));
    used = b.larger(b.number(8), b.smaller(bytes, fresh));
  }
  _clearPayload(b, result, used);
  b.write(result, heapFormat.count, length);
  b.end = Return(result);
}

/// A call takes longer than to clear so many bytes in place.
const _few = 256;

/// The aligned size of an array of [length] elements, in the block that
/// follows the check. Test the count before scaling it or adding the header.
(WordBlock, ValueId) _arrayBytes(
  WordBuilder f,
  WordBlock entry,
  ValueId length,
  int stride,
) {
  final fits = f.block(), exhausted = f.block();
  // The first page has the header. A row of ones is one instruction.
  final limit = (_reserve - 4096) ~/ stride;
  entry.branch(entry.less(entry.number(limit), length), exhausted, fits);
  _abort(exhausted);
  // A whole-word array already ends on a word boundary.
  return (
    fits,
    stride == 1
        ? fits.alignedBytes(length, header: heapFormat.payload)
        : fits.offset(fits.scaled(length, stride), heapFormat.payload),
  );
}

/// Include the type, elements and final padding even on a recycled grant.
void _clearPayload(WordBlock b, ValueId result, ValueId bytes) {
  final start = heapFormat.offsetOf(0);
  b.call(Declaration(library: 'libc', name: 'memset'), [
    b.offset(result, start),
    b.number(0),
    b.offset(bytes, -start),
  ]);
}

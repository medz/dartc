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
  final [tag, length] = entry.parameters;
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
        [tag, length, bytes],
        collects: true,
        signature: _returnsReference,
      );
      fits.end = Return(fits.add(result));
    } else {
      _returnCleared(fits, tag, length, bytes, plan.indexed);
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
    b = fits;
    result = b.add(_allocation(tag, bytes));
  }
  if (like == allocateUnset) {
    // The caller fills the payload. Equality also reads the padding at
    // the end of the last word. For an empty String this is the count.
    final zero = b.number(0);
    b.write(result, heapFormat.offsetOf(0), zero);
    b.write(b.sum(result, bytes), -8, zero);
  } else {
    _clearPayload(b, result, bytes);
  }
  b.write(result, heapFormat.count, length);
  b.end = Return(result);
  return f.finish(signature: _returnsReference);
}

CallDirect _allocation(ValueId tag, ValueId bytes) => CallDirect(
  allocateObject,
  [tag, bytes],
  collects: true,
  signature: _returnsReference,
);

LirFunction _cleared(bool indexed) {
  final f = WordBuilder(_allocateCleared);
  final entry = f.block(3);
  final [tag, length, bytes] = entry.parameters;
  _returnCleared(entry, tag, length, bytes, indexed);
  return f.finish(signature: _returnsReference);
}

/// Returns a new array whose elements are zero. Only what an earlier object may
/// have used needs to be cleared.
void _returnCleared(
  WordBlock b,
  ValueId tag,
  ValueId length,
  ValueId bytes,
  bool indexed,
) {
  final heap = indexed ? b.add(DataAddress(heapState)) : null;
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
  entry.end = Branch(
    entry.less(entry.number(limit), length),
    exhausted.edge(),
    fits.edge(),
  );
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
  b.add(
    CallDirect(Declaration(library: 'libc', name: 'memset'), [
      b.offset(result, start),
      b.number(0),
      b.offset(bytes, -start),
    ]),
  );
}

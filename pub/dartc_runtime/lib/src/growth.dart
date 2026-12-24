part of '../dartc_runtime.dart';

const _extendHeap = Declaration(library: 'dartc:runtime', name: 'extendHeap');

/// Makes the heap at the first parameter usable from the second one up to the
/// third, with the parts of its tables that such objects can need.
LirFunction _extend(
  _Features features,
  Declaration commit,
  PageServices pages,
) {
  final f = WordBuilder(_extendHeap), start = f.block(3);
  final failed = f.block()..cold = true, done = f.block();
  final [base, from, to] = start.parameters;
  var b = f.block();
  start.end = Branch(start.add(SignedLessI64(from, to)), b.edge(), done.edge());
  final before = b.distance(base, from), after = b.distance(base, to);
  final added = b.distance(before, after);

  void part(int at, int share, {bool backwards = false, int beyond = 0}) {
    ValueId shared(ValueId bytes) =>
        share == 1 ? bytes : b.add(UnsignedDivideI64(bytes, b.number(share)));
    final offset = shared(backwards ? after : before);
    final place = b.offset(base, at - beyond);
    final status = b.call(commit, [
      b.add(backwards ? SubI64(place, offset) : AddI64(place, offset)),
      b.offset(shared(added), beyond),
      b.number(3),
    ]);
    final next = f.block();
    b.end = Branch(status, failed.edge(), next.edge());
    b = next;
  }

  part(0, 1);
  // The search for free lines marks the end of the heap too.
  part(_work, 8 * _granule, backwards: true, beyond: 8);
  // Each of the other tables has a word for an object that it can name.
  const share = _minimum ~/ 8;
  part(_work, share);
  if (features.weak) part(_workEnd, share, backwards: true);
  if (features.dartEvents) {
    part(_workEnd, _reserve ~/ features._queueBytes(resource: false));
  }
  if (features.native) {
    part(
      features.registrations,
      _reserve ~/ features._queueBytes(resource: true),
    );
  }
  b.end = Jump(done.edge());
  _abort(failed, pages);
  done.end = Return(done.number(0));
  return f.finish();
}

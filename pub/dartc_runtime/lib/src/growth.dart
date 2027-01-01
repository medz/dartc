part of '../dartc_runtime.dart';

const _extendHeap = Declaration(library: 'dartc:runtime', name: 'extendHeap');
const _emptyWork = Declaration(library: 'dartc:runtime', name: 'emptyWork');

/// Has the system count the heap at [start] as used from [end] up to [to].
void _extendTo(
  WordBlock b,
  PageServices pages,
  ValueId start,
  ValueId end,
  ValueId to,
) {
  if (pages.commit != null) b.call(_extendHeap, [start, end, to]);
  if (pages.unsaved case final advice?) {
    b.call(discardPages, [end, b.distance(end, to), b.number(advice + 1)]);
  }
}

/// Gives back what the first bytes of an empty work stack take.
LirFunction _emptied(HeapPlan plan) {
  final f = WordBuilder(_emptyWork), b = f.block(2);
  final [from, bytes] = b.parameters;
  if (plan.commitsOnUse) {
    b.call(retirePages, [from, bytes]);
  } else {
    b.call(discardPages, [from, bytes, b.number(4)]);
  }
  b.end = Return(b.number(0));
  return f.finish();
}

/// Makes the heap at the first parameter usable from the second one up to the
/// third, with the parts of its tables that such objects can need.
LirFunction _extend(_Features features, Declaration commit) {
  final f = WordBuilder(_extendHeap), start = f.block(3);
  final failed = f.block()..cold = true, done = f.block();
  final [base, from, to] = start.parameters;
  var b = f.block();
  start.branch(start.less(from, to), b, done);
  final before = b.distance(base, from), after = b.distance(base, to);
  final added = b.distance(before, after);

  final space = features.plan.space;
  void part(int at, int share, {bool backwards = false, int beyond = 0}) {
    ValueId shared(ValueId bytes) =>
        share == 1 ? bytes : b.divided(bytes, b.number(share));
    final offset = shared(backwards ? after : before);
    final place = b.offset(base, at - beyond);
    final status = b.call(commit, [
      b.add(backwards ? SubI64(place, offset) : AddI64(place, offset)),
      b.offset(shared(added), beyond),
      b.number(3),
    ]);
    final next = f.block();
    b.branch(status, failed, next);
    b = next;
  }

  part(0, 1);
  // The search for free lines marks the end of the heap too.
  part(space.workStart, 8 * _granule, backwards: true, beyond: 8);
  // Each of the other tables has a word for an object that it can name.
  const share = _minimum ~/ 8;
  if (!features.plan.commitsOnUse) {
    part(space.workStart, share);
    if (features.weak) part(space.workEnd, share, backwards: true);
  }
  if (features.dartEvents) {
    part(space.workEnd, space.objects ~/ features._queueBytes(resource: false));
  }
  if (features.native) {
    part(
      features.registrations,
      space.objects ~/ features._queueBytes(resource: true),
    );
  }
  b.jump(done);
  _abort(failed);
  done.end = Return(done.number(0));
  return f.finish();
}

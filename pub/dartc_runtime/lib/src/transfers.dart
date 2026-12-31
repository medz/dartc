part of '../dartc_runtime.dart';

/// Move a checked byte range. The caller keeps both buffers live until
/// all workers have joined, including when the ranges overlap.
const moveMemory = Declaration(library: 'dartc:runtime', name: 'moveMemory');
const divideTrips = Declaration(library: 'dartc:runtime', name: 'divideTrips');
const _copyRange = Declaration(library: 'dartc:runtime', name: 'copyRange');
const moveBytes = Declaration(library: 'libc', name: 'memmove');

/// Sets a count of bytes to one value.
const fillBytes = Declaration(library: 'libc', name: 'memset');

/// A transfer can split only if no destination byte is a source byte.
/// An overlapping transfer has the as-if-temporary semantics of memmove.
List<LirFunction> transferServices(
  String Function(Declaration) symbol,
  int grain,
) {
  final f = WordBuilder(moveMemory), start = f.block(3);
  final check = f.block(), split = f.block(), serial = f.block();
  final [to, from, count] = start.parameters;
  start.branch(start.less(count, start.number(2 * grain)), serial, check);
  final distance = check.minus(to, from);
  final gap = _max(check, distance, check.minus(from, to));
  check.branch(check.less(gap, count), serial, split);
  serial.end = Return(serial.call(moveBytes, [to, from, count]));

  final table = split.add(StackSpace(8)),
      job = split.add(StackSpace(jobArguments + 16));
  final one = split.number(1);
  split.write(table, 0, job);
  split.write(job, 0, split.data(symbol(_copyRange)));
  split.write(job, jobUpper, count);
  split.write(job, jobArguments, to);
  split.write(job, jobArguments + 8, from);
  split.call(runRanges, [table, one, one, split.number(grain)]);
  split.end = Return(to);
  return [f.finish(), _transferRange()];
}

LirFunction _transferRange() {
  final f = WordBuilder(_copyRange), b = f.block(1);
  final range = b.parameters.single;
  final context = b.read(range, 0);
  final first = b.read(range, rangeFirst), past = b.read(range, rangePast);
  b.call(moveBytes, [
    b.sum(b.read(context, jobArguments), first),
    b.sum(b.read(context, jobArguments + 8), first),
    b.minus(past, first),
  ]);
  b.end = Return(b.number(0));
  return f.finish();
}

/// Lets several threads do the trips of a loop. Its record starts with a number
/// of addresses, and all that the loop reads or writes there has to be in the
/// arena of the caller. That keeps the arrays where they are, and only the
/// caller could free them. Memory from C can have other rights on another
/// thread. Gives whether all trips are done.
LirFunction tripService() {
  final f = WordBuilder(divideTrips), start = f.block(3);
  final check = f.block(1), next = f.block(), divide = f.block();
  final alone = f.block();
  final [job, addresses, grain] = start.parameters;
  start.jump(check, [start.offset(job, jobArguments)]);
  final at = check.parameters.single;
  check.branch(check.call(inArena, [check.read(at, 0)]), next, alone);
  final end = next.sum(
    next.offset(job, jobArguments - 8),
    next.times(addresses, next.number(8)),
  );
  next.fork(
    next.equal(at, end),
    divide.edge(),
    check.edge([next.offset(at, 8)]),
  );
  final table = divide.add(StackSpace(8)), one = divide.number(1);
  divide.write(table, 0, job);
  divide.call(runRanges, [table, one, one, grain]);
  divide.end = Return(one);
  alone.end = Return(alone.number(0));
  return f.finish();
}

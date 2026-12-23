part of '../dartc_runtime.dart';

/// Move a checked byte range. The caller keeps both buffers live until
/// all workers have joined, including when the ranges overlap.
const moveMemory = (library: 'dartc:runtime', name: 'moveMemory');
const _copyRange = (library: 'dartc:runtime', name: 'copyRange');
const moveBytes = (library: 'libc', name: 'memmove');

/// Sets a count of bytes to one value.
const fillBytes = (library: 'libc', name: 'memset');

/// A transfer can split only if no destination byte is a source byte.
/// An overlapping transfer has the as-if-temporary semantics of memmove.
List<LirFunction> transferServices(
  String Function(Declaration) symbol,
  int grain,
) {
  final f = WordBuilder(moveMemory), start = f.block(3);
  final check = f.block(), split = f.block(), serial = f.block();
  final [to, from, count] = start.parameters;
  start.end = Branch(
    start.add(SignedLessI64(count, start.number(2 * grain))),
    serial.edge(),
    check.edge(),
  );
  final distance = check.add(SubI64(to, from));
  final gap = _max(check, distance, check.add(SubI64(from, to)));
  check.end = Branch(
    check.add(SignedLessI64(gap, count)),
    serial.edge(),
    split.edge(),
  );
  serial.end = Return(serial.call(moveBytes, [to, from, count]));

  final table = split.add(StackSpace(8)),
      job = split.add(StackSpace(_args + 16));
  final one = split.number(1);
  split.write(table, 0, job);
  split.write(job, _action, split.add(DataAddress(symbol(_copyRange))));
  split.write(job, _upper, count);
  split.write(job, _args, to);
  split.write(job, _args + 8, from);
  split.call(runRanges, [table, one, one, split.number(grain)]);
  split.end = Return(to);
  return [f.finish(), _transferRange()];
}

LirFunction _transferRange() {
  final f = WordBuilder(_copyRange), b = f.block(1);
  final range = b.parameters.single;
  final context = b.read(range, _context);
  final first = b.read(range, _first), past = b.read(range, _past);
  b.call(moveBytes, [
    b.add(AddI64(b.read(context, _args), first)),
    b.add(AddI64(b.read(context, _args + 8), first)),
    b.add(SubI64(past, first)),
  ]);
  b.end = Return(b.number(0));
  return f.finish();
}

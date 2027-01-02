part of '../../services.dart';

const _signalMask = Declaration(library: 'linux', name: 'signalMask');
const _workerBytes = 2 * stackGuardBytes;
const _recordAt = _workerBytes - workerNodeBytes;

LirFunction _reserveWorker() {
  final f = WordBuilder(mapWorker), start = f.block();
  final protect = f.block(),
      done = f.block(),
      release = f.block(),
      fail = f.block();
  final size = start.number(_workerBytes), zero = start.number(0);
  final base = start.call(mapPages, [
    zero,
    size,
    zero,
    start.number(0x22),
    start.number(-1),
    zero,
  ]);
  start.end = Branch(start.offset(base, 1), protect.edge(), fail.edge());
  final status = protect.call(protectPages, [
    protect.offset(base, stackGuardBytes),
    protect.number(_workerBytes - stackGuardBytes),
    protect.number(3),
  ]);
  protect.end = Branch(status, release.edge(), done.edge());
  done.end = Return(done.offset(base, _recordAt));
  release.call(unmapPages, [base, size]);
  release.end = Jump(fail.edge());
  fail.end = Return(zero);
  return f.finish();
}

LirFunction _releaseWorker() {
  final f = WordBuilder(unmapWorker), start = f.block(1);
  final base = start.offset(start.parameters.single, -_recordAt);
  start.end = Return(
    start.call(unmapPages, [base, start.number(_workerBytes)]),
  );
  return f.finish();
}

/// Only the owner can run a host signal handler. The child inherits a blocked
/// mask and has no reason to enter host code or touch the owner's TLS.
LirFunction _launchWorker() {
  final f = WordBuilder(startWorker), start = f.block(2);
  final launch = f.block(),
      failed = f.block(),
      fatal = f.block(),
      done = f.block();
  final [entry, node] = start.parameters;
  final all = start.add(StackSpace(16)), saved = start.offset(all, 8);
  final zero = start.number(0), bytes = start.number(8);
  start.write(all, 0, start.number(-1));
  const block = 0, set = 2;
  final error = start.call(_signalMask, [
    start.number(block),
    all,
    saved,
    bytes,
  ]);
  start.end = Branch(error, failed.edge(), launch.edge());
  failed.end = Return(failed.number(1));
  final tid = launch.call(cloneThread, [
    entry,
    node,
    launch.offset(node, workerHandle),
  ]);
  final restore = launch.call(_signalMask, [
    launch.number(set),
    saved,
    zero,
    bytes,
  ]);
  launch.end = Branch(restore, fatal.edge(), done.edge());
  fatal.end = Return(fatal.call(abortProcess, []));
  done.end = Return(done.add(SignedLessI64(tid, zero)));
  return f.finish();
}

/// CLONE_PARENT_SETTID publishes the TID before the parent returns. On exit
/// the kernel clears that same word and wakes a *shared* futex. Only after
/// observing zero may the parent unmap the stack and its record.
LirFunction _awaitWorker() {
  final f = WordBuilder(joinWorker), start = f.block(1);
  final check = f.block(), wait = f.block(), done = f.block();
  final address = start.offset(start.parameters.single, workerHandle);
  start.end = Jump(check.edge());
  final tid = check.add(AcquireWord(address, .word32));
  check.end = Branch(tid, wait.edge(), done.edge());
  sleepOnWord(f, wait, address, tid, check.edge(), shared: true);
  done.end = Return(done.number(0));
  return f.finish();
}

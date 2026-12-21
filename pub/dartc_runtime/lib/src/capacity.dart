part of '../dartc_runtime.dart';

const _sysconf = (library: 'libc', name: 'sysconf');
const _affinity = (library: 'libc', name: 'sched_getaffinity');
const _cpuCount = (library: 'libc', name: '__sched_cpucount');
const _sysinfo = (library: 'libc', name: 'sysinfo');
const _sysctl = (library: 'libc', name: 'sysctl');
const _clock = (library: 'libc', name: 'clock_gettime');
const _capacity = (library: 'dartc:runtime', name: 'capacity');

/// Work changes every batch. The load average changes over seconds, and
/// even asking for online CPUs can open a file on Linux. Only the owner
/// samples the host, at most once a second while the pool is in use.
(WordBlock, ValueId) _sampleCapacity(
  WordBuilder f,
  WordBlock own,
  ValueId pool,
  bool linux,
) {
  final sample = f.block(), choose = f.block(1);
  final now = _now(own, linux);
  own.end = Branch(
    own.add(SignedLessI64(now, own.read(pool, _nextSample))),
    choose.edge([own.read(pool, _available)]),
    sample.edge(),
  );
  final slots = sample.call(_capacity, []);
  sample.write(pool, _available, slots);
  sample.write(pool, _nextSample, sample.offset(now, 1000000000));
  sample.end = Jump(choose.edge([slots]));
  return (choose, choose.parameters.single);
}

/// Estimate extra workers separately from the running caller. Scale the
/// CPU set by the host's share of runnable work under contention.
LirFunction _capacityOf({required bool linux}) {
  final f = WordBuilder(_capacity);
  final begin = f.block(), serial = f.block(), query = f.block();
  final zero = begin.number(0);
  final online = begin.add(
    CallDirect(_sysconf, [begin.number(linux ? 84 : 58)]),
  );
  begin.end = Branch(
    begin.add(SignedLessI64(zero, online)),
    query.edge(),
    serial.edge(),
  );
  serial.end = Return(zero);
  final count = linux ? f.block() : null;
  final load = f.block(1), adjust = f.block(), skip = f.block();
  if (count != null) {
    // CPU_COUNT_S, including non-contiguous sets. A failed query gives
    // no license to assume the caller can use every online processor.
    const bytes = 1024;
    final mask = query.add(StackSpace(bytes));
    final size = query.number(bytes);
    final status = query.add(CallDirect(_affinity, [zero, size, mask]));
    query.end = Branch(
      query.add(ZeroExtendI32(status)),
      serial.edge(),
      count.edge(),
    );
    final cpus = count.add(CallDirect(_cpuCount, [size, mask]));
    count.end = Jump(load.edge([count.add(ZeroExtendI32(cpus))]));
  } else {
    query.end = Jump(load.edge([online]));
  }
  final allowed = load.parameters.single;
  final sample = load.add(StackSpace(linux ? 112 : 24));
  final ValueId status;
  if (linux) {
    // struct sysinfo.loads[0], in units of 1 / (1 << SI_LOAD_SHIFT).
    status = load.add(CallDirect(_sysinfo, [sample]));
  } else {
    // Darwin CTL_VM, VM_LOADAVG. The scale follows three fixed-point words.
    final name = load.add(StackSpace(8)), size = load.add(StackSpace(8));
    final two = load.number(2);
    load.add(StoreWord(name, two, .word32));
    load.add(StoreWord(name, two, .word32, 4));
    load.add(StoreWord(size, load.number(24), .word));
    status = load.add(
      CallDirect(_sysctl, [name, two, sample, size, zero, zero]),
    );
  }
  load.end = Branch(
    load.add(ZeroExtendI32(status)),
    skip.edge(),
    adjust.edge(),
  );
  skip.end = Return(allowed);
  final average = linux
      ? adjust.add(LoadWord(sample, .word, 8))
      : adjust.add(LoadWord(sample, .word32));
  final scale = linux
      ? adjust.number(1 << 16)
      : adjust.add(LoadWord(sample, .word, 16));
  final demand = adjust.offset(
    adjust.add(UnsignedDivideI64(average, scale)),
    1,
  );
  final share = adjust.add(
    UnsignedDivideI64(adjust.add(MulI64(allowed, online)), demand),
  );
  adjust.end = Return(
    adjust.add(
      SelectI64(adjust.add(SignedLessI64(online, demand)), share, allowed),
    ),
  );
  return f.finish();
}

/// Stopwatch measures elapsed time in nanoseconds. CLOCK_MONOTONIC_RAW
/// is clock 4 on both Darwin and Linux. On Darwin the ordinary monotonic
/// clock rounds to microseconds, losing short intervals entirely.
LirFunction sampleClock() {
  final f = WordBuilder(monotonicTime);
  final entry = f.block();
  entry.end = Return(_nanoseconds(entry, 4));
  return f.finish();
}

/// The time the OS took to schedule a new branch matters sooner than the
/// load average. Recheck at each split, with no global mutable history.
ValueId _now(WordBlock block, bool linux) => _nanoseconds(block, linux ? 1 : 6);

ValueId _nanoseconds(WordBlock block, int clock) {
  final sample = block.add(StackSpace(16)), zero = block.number(0);
  block.add(StoreWord(sample, zero, .word));
  block.add(StoreWord(sample, zero, .word, 8));
  block.add(CallDirect(_clock, [block.number(clock), sample]));
  final seconds = block.add(LoadWord(sample, .word));
  final nanos = block.add(LoadWord(sample, .word, 8));
  return block.add(
    AddI64(block.add(MulI64(seconds, block.number(ticksPerSecond))), nanos),
  );
}

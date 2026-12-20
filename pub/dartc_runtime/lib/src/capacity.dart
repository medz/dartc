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
LirFunction _capacityOf(WorkerHost host) {
  final f = WordBuilder(_capacity);
  final begin = f.block(), serial = f.block();
  final zero = begin.number(0);
  serial.end = Return(zero);
  if (host == .kernel) {
    final load = _permittedCpus(f, begin, serial);
    return _scaleCapacity(f, load, null, zero, true);
  }
  final linux = host == .linux;
  final query = f.block();
  final online = begin.add(
    CallDirect(_sysconf, [begin.number(linux ? 84 : 58)]),
  );
  begin.end = Branch(
    begin.add(SignedLessI64(zero, online)),
    query.edge(),
    serial.edge(),
  );
  final count = linux ? f.block() : null;
  final load = f.block(1);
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
  return _scaleCapacity(f, load, online, zero, linux);
}

/// The kernel returns the number of bytes it actually initialized. Count
/// exactly those words, including sparse sets. Every inner iteration clears
/// one set bit and each outer iteration advances by one native mask word.
WordBlock _permittedCpus(WordBuilder f, WordBlock start, WordBlock serial) {
  const bytes = 1024;
  final next = f.block(2), bits = f.block(2), clear = f.block();
  final advance = f.block(), load = f.block(1);
  final mask = start.add(StackSpace(bytes)), zero = start.number(0);
  final size = start.call(_affinity, [zero, start.number(bytes), mask]);
  final end = start.add(AddI64(mask, size));
  start.end = Branch(
    start.add(SignedLessI64(zero, size)),
    next.edge([mask, zero]),
    serial.edge(),
  );
  final [at, total] = next.parameters;
  next.end = Jump(bits.edge([next.read(at, 0), total]));
  final [word, count] = bits.parameters;
  bits.end = Branch(word, clear.edge(), advance.edge());
  final rest = clear.add(AndI64(word, clear.offset(word, -1)));
  clear.end = Jump(bits.edge([rest, clear.offset(count, 1)]));
  final after = advance.offset(at, 8);
  advance.end = Branch(
    advance.add(SignedLessI64(after, end)),
    next.edge([after, count]),
    load.edge([count]),
  );
  return load;
}

LirFunction _scaleCapacity(
  WordBuilder f,
  WordBlock load,
  ValueId? online,
  ValueId zero,
  bool linux,
) {
  final adjust = f.block(), skip = f.block();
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
  // A <= P. When demand <= A, the result is A without a sysfs query.
  final scaleByHost = online == null ? f.block() : adjust;
  if (online == null) {
    adjust.end = Branch(
      adjust.add(SignedLessI64(allowed, demand)),
      scaleByHost.edge(),
      skip.edge(),
    );
    online = scaleByHost.call(_online, [allowed]);
  }
  final share = scaleByHost.add(
    UnsignedDivideI64(scaleByHost.add(MulI64(allowed, online)), demand),
  );
  scaleByHost.end = Return(
    scaleByHost.add(
      SelectI64(scaleByHost.add(SignedLessI64(online, demand)), share, allowed),
    ),
  );
  return f.finish();
}

const _openAt = (library: 'linux', name: 'openAt');
const _readFile = (library: 'linux', name: 'read');
const _closeFile = (library: 'linux', name: 'close');
const _online = (library: 'linux', name: 'online');
const linuxOnlineFile = 'linux.onlineFile';
Uint8List linuxOnlinePath() =>
    Uint8List.fromList('/sys/devices/system/cpu/online\x00'.codeUnits);

/// The load average belongs to the whole host, even in a smaller cpuset.
/// Read its online list only when this can change the budget. Without sysfs
/// the affinity count remains a lower bound on the number online.
LirFunction _onlineCpus() {
  final f = WordBuilder(_online), start = f.block(1);
  final read = f.block(3),
      error = f.block(),
      close = f.block(1),
      done = f.block(1);
  final scan = f.block(5);
  final allowed = start.parameters.single, zero = start.number(0);
  const bytes = 128, closeOnExec = 0x80000, nonblock = 0x800;
  final buffer = start.add(StackSpace(bytes));
  final fd = start.call(_openAt, [
    start.number(-100),
    start.add(DataAddress(linuxOnlineFile)),
    start.number(closeOnExec | nonblock),
    zero,
  ]);
  final none = start.number(-1);
  start.end = Branch(
    start.add(SignedLessI64(fd, zero)),
    done.edge([allowed]),
    read.edge([zero, none, none]),
  );
  final n = read.call(_readFile, [fd, buffer, read.number(bytes)]);
  read.end = Branch(
    read.add(SignedLessI64(zero, n)),
    scan.edge([buffer, read.add(AddI64(buffer, n)), ...read.parameters]),
    error.edge(),
  );
  error.end = Branch(
    error.offset(n, 4),
    close.edge([allowed]),
    read.edge(read.parameters),
  );
  _cpuList(f, scan, read, close, allowed);
  close.call(_closeFile, [fd]);
  close.end = Jump(done.edge([_max(close, allowed, close.parameters.single)]));
  done.end = Return(done.parameters.single);
  return f.finish();
}

/// CPU lists contain singleton numbers and inclusive ranges. Carry an
/// unfinished field across short reads. A missing or truncated range cannot
/// grant extra workers. The affinity query admits at most 8192 processors.
void _cpuList(
  WordBuilder f,
  WordBlock scan,
  WordBlock read,
  WordBlock close,
  ValueId allowed,
) {
  final digit = f.block(),
      separator = f.block(),
      range = f.block(),
      count = f.block();
  final delimiter = f.block(), comma = f.block(), next = f.block(3);
  final [at, end, total, first, number] = scan.parameters;
  final byte = scan.add(LoadWord(at, .byte));
  final zero = scan.number(0),
      none = scan.number(-1),
      value = scan.offset(byte, -48);
  final invalid = close.edge([allowed]);
  final other = scan.add(
    OrI64(
      scan.add(SignedLessI64(value, zero)),
      scan.add(SignedLessI64(scan.number(9), value)),
    ),
  );
  scan.end = Branch(other, separator.edge(), digit.edge());
  final timesTen = digit.add(
    MulI64(_max(digit, number, zero), digit.number(10)),
  );
  final parsed = digit.add(AddI64(timesTen, value));
  digit.end = Branch(
    digit.add(SignedLessI64(parsed, digit.number(8192))),
    next.edge([total, first, parsed]),
    invalid,
  );
  separator.end = Branch(
    separator.offset(byte, -45),
    count.edge(),
    range.edge(),
  );
  final bad = range.add(
    OrI64(range.add(SignedLessI64(number, zero)), range.offset(first, 1)),
  );
  range.end = Branch(bad, invalid, next.edge([total, number, none]));
  final from = count.add(SelectI64(count.offset(first, 1), first, number));
  final last = count.add(SubI64(number, from));
  final size = count.offset(count.add(AddI64(total, last)), 1);
  final negative = count.add(OrI64(number, last));
  count.end = Branch(
    count.add(SignedLessI64(negative, zero)),
    invalid,
    delimiter.edge(),
  );
  delimiter.end = Branch(
    delimiter.offset(byte, -10),
    comma.edge(),
    close.edge([size]),
  );
  comma.end = Branch(
    comma.offset(byte, -44),
    invalid,
    next.edge([size, none, none]),
  );
  final after = next.offset(at, 1);
  next.end = Branch(
    next.add(SubI64(end, after)),
    scan.edge([after, end, ...next.parameters]),
    read.edge(next.parameters),
  );
}

/// The time the OS took to schedule a new branch matters sooner than the
/// load average. Recheck at each split, with no global mutable history.
ValueId _now(WordBlock block, bool linux) {
  final sample = block.add(StackSpace(16)), zero = block.number(0);
  block.add(StoreWord(sample, zero, .word));
  block.add(StoreWord(sample, zero, .word, 8));
  block.add(CallDirect(_clock, [block.number(linux ? 1 : 6), sample]));
  final seconds = block.add(LoadWord(sample, .word));
  final nanos = block.add(LoadWord(sample, .word, 8));
  return block.add(
    AddI64(block.add(MulI64(seconds, block.number(1000000000))), nanos),
  );
}

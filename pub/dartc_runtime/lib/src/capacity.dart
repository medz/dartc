part of '../dartc_runtime.dart';

const systemSetting = Declaration(library: 'libc', name: 'sysconf');
const _affinity = Declaration(library: 'libc', name: 'sched_getaffinity');
const _sysinfo = Declaration(library: 'libc', name: 'sysinfo');
const _sysctl = Declaration(library: 'libc', name: 'sysctl');
const clockTime = Declaration(library: 'libc', name: 'clock_gettime');
const _capacity = Declaration(library: 'dartc:runtime', name: 'capacity');

/// Work changes every batch. The load average changes over seconds, and
/// even asking for online CPUs can open a file on Linux. Only the owner
/// samples the host, at most once a second while the pool is in use.
(WordBlock, ValueId) _sampleCapacity(
  WordBuilder f,
  WordBlock own,
  ValueId pool,
  Host host,
) {
  final sample = f.block(), choose = f.block(1);
  final now = _now(own, host);
  own.fork(
    own.less(now, own.read(pool, _nextSample)),
    choose.edge([own.read(pool, _available)]),
    sample.edge(),
  );
  final slots = sample.call(_capacity, []);
  sample.write(pool, _available, slots);
  sample.write(pool, _nextSample, sample.offset(now, 1000000000));
  sample.jump(choose, [slots]);
  return (choose, choose.parameters.single);
}

/// Estimate extra workers separately from the running caller. Scale the
/// CPU set by the host's share of runnable work under contention.
LirFunction _capacityOf(Host host) {
  final f = WordBuilder(_capacity);
  final begin = f.block();
  ValueId online() => begin.call(systemSetting, [begin.number(58)]);
  if (host == .windows) {
    begin.end = Return(online());
    return f.finish();
  }
  final serial = f.block(), zero = begin.number(0);
  serial.end = Return(zero);
  if (host == .linux) {
    final load = _permittedCpus(f, begin, serial);
    return _scaleCapacity(f, load, null, zero, true);
  }
  final all = online();
  final query = f.block();
  begin.branch(begin.less(zero, all), query, serial);
  final load = f.block(1);
  query.jump(load, [all]);
  return _scaleCapacity(f, load, all, zero, false);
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
  final end = start.sum(mask, size);
  start.fork(start.less(zero, size), next.edge([mask, zero]), serial.edge());
  final [at, total] = next.parameters;
  next.jump(bits, [next.read(at, 0), total]);
  final [word, count] = bits.parameters;
  bits.branch(word, clear, advance);
  final rest = clear.both(word, clear.offset(word, -1));
  clear.jump(bits, [rest, clear.offset(count, 1)]);
  final after = advance.offset(at, 8);
  advance.fork(
    advance.less(after, end),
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
    status = load.call(_sysinfo, [sample]);
  } else {
    // Darwin CTL_VM, VM_LOADAVG. The scale follows three fixed-point words.
    final name = load.add(StackSpace(8)), size = load.add(StackSpace(8));
    final two = load.number(2);
    load.store(name, two, .word32);
    load.store(name, two, .word32, 4);
    load.write(size, 0, load.number(24));
    status = load.call(_sysctl, [name, two, sample, size, zero, zero]);
  }
  load.branch(load.add(ZeroExtendI32(status)), skip, adjust);
  skip.end = Return(allowed);
  final average = linux ? adjust.read(sample, 8) : adjust.load(sample, .word32);
  final scale = linux ? adjust.number(1 << 16) : adjust.read(sample, 16);
  final demand = adjust.offset(adjust.divided(average, scale), 1);
  // A <= P. When demand <= A, the result is A without a sysfs query.
  final scaleByHost = online == null ? f.block() : adjust;
  if (online == null) {
    adjust.branch(adjust.less(allowed, demand), scaleByHost, skip);
    online = scaleByHost.call(_online, [allowed]);
  }
  final share = scaleByHost.divided(scaleByHost.times(allowed, online), demand);
  scaleByHost.end = Return(
    scaleByHost.choose(scaleByHost.less(online, demand), share, allowed),
  );
  return f.finish();
}

const _openAt = Declaration(library: 'linux', name: 'openAt');
const _readFile = Declaration(library: 'linux', name: 'read');
const _closeFile = Declaration(library: 'linux', name: 'close');
const _online = Declaration(library: 'dartc:runtime', name: 'online');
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
    start.data(linuxOnlineFile),
    start.number(closeOnExec | nonblock),
    zero,
  ]);
  final none = start.number(-1);
  start.fork(
    start.less(fd, zero),
    done.edge([allowed]),
    read.edge([zero, none, none]),
  );
  final n = read.call(_readFile, [fd, buffer, read.number(bytes)]);
  read.fork(
    read.less(zero, n),
    scan.edge([buffer, read.sum(buffer, n), ...read.parameters]),
    error.edge(),
  );
  error.fork(
    error.offset(n, 4),
    close.edge([allowed]),
    read.edge(read.parameters),
  );
  _cpuList(f, scan, read, close, allowed);
  close.call(_closeFile, [fd]);
  close.jump(done, [_max(close, allowed, close.parameters.single)]);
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
  final byte = scan.load(at, .byte);
  final zero = scan.number(0),
      none = scan.number(-1),
      value = scan.offset(byte, -48);
  final invalid = close.edge([allowed]);
  final other = scan.either(
    scan.less(value, zero),
    scan.less(scan.number(9), value),
  );
  scan.branch(other, separator, digit);
  final timesTen = digit.times(_max(digit, number, zero), digit.number(10));
  final parsed = digit.sum(timesTen, value);
  digit.fork(
    digit.less(parsed, digit.number(8192)),
    next.edge([total, first, parsed]),
    invalid,
  );
  separator.branch(separator.offset(byte, -45), count, range);
  final bad = range.either(range.less(number, zero), range.offset(first, 1));
  range.fork(bad, invalid, next.edge([total, number, none]));
  final from = count.choose(count.offset(first, 1), first, number);
  final last = count.minus(number, from);
  final size = count.offset(count.sum(total, last), 1);
  final negative = count.either(number, last);
  count.fork(count.less(negative, zero), invalid, delimiter.edge());
  delimiter.fork(delimiter.offset(byte, -10), comma.edge(), close.edge([size]));
  comma.fork(comma.offset(byte, -44), invalid, next.edge([size, none, none]));
  final after = next.offset(at, 1);
  next.fork(
    next.minus(end, after),
    scan.edge([after, end, ...next.parameters]),
    read.edge(next.parameters),
  );
}

/// Reads a clock in nanoseconds. Elapsed time needs CLOCK_MONOTONIC_RAW, which
/// is clock 4 on both Darwin and Linux. On Darwin the ordinary monotonic
/// clock rounds to microseconds, losing short intervals entirely.
LirFunction sampleClock(Declaration id, int clock) {
  final f = WordBuilder(id);
  final entry = f.block();
  entry.end = Return(_nanoseconds(entry, clock));
  return f.finish();
}

/// The time the OS took to schedule a new branch matters sooner than the
/// load average. Recheck at each split, with no global mutable history.
ValueId _now(WordBlock block, Host host) =>
    _nanoseconds(block, host == .darwin ? 6 : 1);

ValueId _nanoseconds(WordBlock block, int clock) {
  final sample = block.add(StackSpace(16)), zero = block.number(0);
  block.write(sample, 0, zero);
  block.write(sample, 8, zero);
  block.call(clockTime, [block.number(clock), sample]);
  final seconds = block.read(sample, 0);
  final nanos = block.read(sample, 8);
  return block.sum(block.times(seconds, block.number(ticksPerSecond)), nanos);
}

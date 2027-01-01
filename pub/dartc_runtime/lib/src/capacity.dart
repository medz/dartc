part of '../dartc_runtime.dart';

const systemSetting = Declaration(library: 'libc', name: 'sysconf');
const _affinity = Declaration(library: 'libc', name: 'sched_getaffinity');
const _sysinfo = Declaration(library: 'libc', name: 'sysinfo');
const _sysctl = Declaration(library: 'libc', name: 'sysctl');
const clockTime = Declaration(library: 'libc', name: 'clock_gettime');

/// What the pool asks for its threads, which is [processors] unless a program
/// was given a number of threads.
const capacity = Declaration(library: 'dartc:runtime', name: 'capacity');

const processors = Declaration(library: 'dartc:runtime', name: 'processors');

LirFunction _limitCapacity(int maximum) {
  final f = WordBuilder(capacity), b = f.block();
  b.end = Return(minimum(b, b.call(processors, []), b.number(maximum)));
  return f.finish();
}

/// What a collection asks before it shares its work.
///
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

const _openAt = Declaration(library: 'linux', name: 'openAt');
const _readFile = Declaration(library: 'linux', name: 'read');
const _closeFile = Declaration(library: 'linux', name: 'close');

/// How many processors are online, by the list of the kernel in this file.
const _online = Declaration(library: 'dartc:runtime', name: 'online');
const linuxOnlineFile = 'linux.onlineFile';
Uint8List linuxOnlinePath() =>
    Uint8List.fromList('/sys/devices/system/cpu/online\x00'.codeUnits);

/// Reads a clock in nanoseconds. Elapsed time needs CLOCK_MONOTONIC_RAW, which
/// is clock 4 on both Darwin and Linux. On Darwin the ordinary monotonic
/// clock rounds to microseconds, losing short intervals entirely.
LirFunction sampleClock(Declaration id, int clock) {
  final f = WordBuilder(id);
  final entry = f.block();
  entry.end = Return(_nanoseconds(entry, clock));
  return f.finish();
}

ValueId _nanoseconds(WordBlock block, int clock) {
  final sample = block.add(StackSpace(16)), zero = block.number(0);
  block.write(sample, 0, zero);
  block.write(sample, 8, zero);
  block.call(clockTime, [block.number(clock), sample]);
  final seconds = block.read(sample, 0);
  final nanos = block.read(sample, 8);
  return block.sum(block.times(seconds, block.number(ticksPerSecond)), nanos);
}

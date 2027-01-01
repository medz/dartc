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

/// How many processors a process of Linux may use.
const permitted = Declaration(library: 'dartc:runtime', name: 'permitted');

LirFunction _limitCapacity(int maximum) {
  final f = WordBuilder(capacity), b = f.block();
  b.end = Return(minimum(b, b.call(processors, []), b.number(maximum)));
  return f.finish();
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

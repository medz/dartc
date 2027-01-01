part of '../dartc_runtime.dart';

const runRanges = Declaration(library: 'dartc:runtime', name: 'runRanges');
const _submit = Declaration(library: 'dartc:runtime', name: 'submit');
const _drain = Declaration(library: 'dartc:runtime', name: 'drain');
const _stackClaim = Declaration(library: 'dartc:runtime', name: 'claimStack');

/// Whose services a program uses.
enum Host() {
  /// Those of libSystem.
  darwin,

  /// System calls and services of this package.
  linux,

  /// The Windows API and services of this package.
  windows;

  /// Whether this package implements what C programs find in a C library. A
  /// call that fails then gives the negated error, so there is no `errno`.
  bool get hasOwnServices => this != darwin;
}

final synchronizationCalls = {
  abortProcess: 0,
  lockMutex: 1,
  unlockMutex: 1,
  waitCondition: 2,
};

final _teamImports = {
  ...synchronizationCalls,
  wakeAllWaiters: 1,
  wakeWaiter: 1,
  createThread: 4,
  joinThread: 2,
  nativeAllocate: 1,
  nativeFree: 1,
};

/// The same declarations name the imports and check calls in a team.
Map<Declaration, int> threadImports(Host host) {
  if (host == .linux) {
    return {
      ...synchronizationCalls,
      notifyWaiters: 2,
      ...workerStackCalls,
      clockTime: 2,
      _affinity: 3,
    };
  }
  return {
    ..._teamImports,
    if (host == .darwin) ...{
      _mutexInit: 2,
      _mutexDestroy: 1,
      _condInit: 2,
      _condDestroy: 1,
    },
    systemSetting: 1,
    clockTime: 2,
  };
}

/// Where those that write a record or read a range find each word.
const jobRecord = (
  action: 0,
  result: jobResult,
  count: jobUpper,
  arguments: jobArguments,
);
const rangeRecord = (job: 0, first: rangeFirst, past: rangePast);

/// The functions of the pool that are written in Dart, each before those of them
/// that it calls.
const poolFunctions = [
  runRanges,
  _submit,
  closePool,
  _trim,
  openPool,
  _grow,
  poolWorker,
  _drain,
  Declaration(library: 'dartc:runtime', name: 'nanoseconds'),
  processors,
  _online,
  permitted,
];

/// What those call by the names there, with how many arguments.
final poolCalls = <String, (Declaration, int)>{
  'startMutex': (_mutexInit, 2),
  'endMutex': (_mutexDestroy, 1),
  'lockMutex': (lockMutex, 1),
  'unlockMutex': (unlockMutex, 1),
  'startCondition': (_condInit, 2),
  'endCondition': (_condDestroy, 1),
  'waitCondition': (waitCondition, 2),
  'wakeAllWaiters': (wakeAllWaiters, 1),
  'wakeWaiter': (wakeWaiter, 1),
  'notifyWaiters': (notifyWaiters, 2),
  'mapWorker': (mapWorker, 0),
  'unmapWorker': (unmapWorker, 1),
  'startWorker': (startWorker, 2),
  'joinWorker': (joinWorker, 1),
  'nativeAllocate': (nativeAllocate, 1),
  'nativeFree': (nativeFree, 1),
  'createThread': (createThread, 4),
  'joinThread': (joinThread, 2),
  'abortProcess': (abortProcess, 0),
  'clockTime': (clockTime, 2),
  'capacity': (capacity, 0),
  'systemSetting': (systemSetting, 1),
  'affinityOf': (_affinity, 3),
  'hostLoad': (_sysinfo, 1),
  'systemValue': (_sysctl, 6),
  'openAt': (_openAt, 4),
  'readFile': (_readFile, 3),
  'closeFile': (_closeFile, 1),
  'claimStack': (_stackClaim, 0),
};

/// What the pool needs besides [poolFunctions]. A program that has at most
/// [maximum] extra threads has a [capacity] of its own. A caller whose exhausted
/// stack ends only its isolate needs [reservedBytes] before it takes the pool
/// from the others.
List<LirFunction> threadServices({
  required int reservedBytes,
  required int? maximum,
}) => [
  if (maximum != null) _limitCapacity(maximum),
  if (reservedBytes > 0) _claimStack(_stackClaim, reservedBytes),
];

/// An exhausted stack is found here, where nothing is shared yet.
LirFunction _claimStack(Declaration id, int bytes) {
  final f = WordBuilder(id), b = f.block(), zero = b.number(0);
  b.write(b.add(StackSpace(bytes)), 0, zero);
  b.end = Return(zero);
  return f.finish();
}

ValueId minimum(WordBlock block, ValueId a, ValueId b) =>
    block.choose(block.less(a, b), a, b);

ValueId _max(WordBlock block, ValueId a, ValueId b) =>
    block.choose(block.less(a, b), b, a);

/// Ordinary calls consume a whole record. A reduction takes the two limits
/// of its assigned interval and returns its contribution to the wrapped sum.
LirFunction workerEntry(
  Declaration entry,
  MirFunction target, {
  bool reduction = false,
}) {
  final builder = WordBuilder(entry);
  final block = builder.block(1);
  final range = block.parameters.single;
  final args = <ValueId>[];
  if (reduction) {
    args.addAll([block.read(range, rangePast), block.read(range, rangeFirst)]);
    if (target.parameters.length == 3) {
      args.add(block.offset(block.read(range, 0), jobArguments));
    }
  } else {
    final record = block.read(range, 0);
    for (var i = 0; i < target.parameters.length; i++) {
      args.add(block.read(record, jobArguments + 8 * i));
    }
  }
  block.end = Return(
    block.add(
      CallDirect(target.declaration, args, signature: target.signature),
    ),
  );
  return builder.finish();
}

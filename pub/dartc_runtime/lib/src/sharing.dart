part of '../dartc_runtime.dart';

/// What `lib/dart/tracing.dart` has.
const _shareTrace = Declaration(library: 'dartc:runtime', name: 'shareTrace');
const _traceOwn = Declaration(library: 'dartc:runtime', name: 'traceOwn');
const _traceLock = Declaration(library: 'dartc:runtime', name: 'lockTrace');
const _traceClaim = Declaration(library: 'dartc:runtime', name: 'claimTrace');

/// What each thread of a collection runs.
const traceShare = Declaration(library: 'dartc:runtime', name: 'traceShare');

/// Those in the order in which each comes before what it calls, with how many
/// arguments they take.
final tracingFunctions = {
  _shareTrace: 3,
  traceShare: 1,
  _traceOwn: 4,
  _traceLock: 1,
  _traceClaim: 0,
};

/// What those call besides each other, by the names there.
final tracingCalls = {'retirePages': (retirePages, 2)};

/// Tells whether a collection has the threads. Only isolates ask.
const traceOwner = 'dartc.trace';

/// Says that a collection can get threads that trace with it, and how many
/// trace `most` with the one that collects, if the program was given a number.
typedef MarkingThreads = ({int? most});

/// More threads than this find too little to do.
const _mostTracers = 4;

/// What a collection marks alone. Starting threads takes about as long.
const _aloneBytes = stressesCollector ? 1 << 10 : 1 << 17;

/// How many of these bytes each root stands for before it is read.
const _rootBytes = 64;

/// The bytes that the work stack of a thread needs.
///
/// It is halved before each object, which then adds all that it refers to. So
/// wide objects one after another take it to twice what one of them has. An
/// array adds two places each time that it is cut in halves.
int _tracerBytes(HeapPlan plan) {
  final most = plan.layouts.fold(0, (n, l) => max(n, l.references.length));
  return (ownPlaces + 2 * most + 48) * 8;
}

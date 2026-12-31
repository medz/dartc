part of '../dartc_runtime.dart';

/// Gives the threads of the host the isolate of a library that they share, under
/// the lock of the library.
const openHost = Declaration(library: 'dartc:runtime', name: 'openHost');

/// Gives a thread of the host its isolate, which it keeps.
const openThreadHost = Declaration(
  library: 'dartc:runtime',
  name: 'openThreadHost',
);

/// Ends what a thread of the host has in the library. The system calls this
/// when such a thread ends, with its isolate.
const leaveHost = Declaration(library: 'dartc:runtime', name: 'leaveHost');

/// Waits for the workers that have begun to end, except for those that another
/// thread already waits for.
const reapWorkers = Declaration(library: 'dartc:runtime', name: 'reapWorkers');

/// What the loader calls at the end of a library with isolates.
const closeHosts = Declaration(library: 'dartc:runtime', name: 'closeHosts');

/// What the runtime calls in place of what a program does not have.
const doNothing = Declaration(library: 'dartc:runtime', name: 'doNothing');

/// Has the thread go on in another isolate, and gives the one before. This is
/// one instruction of the functions in Dart that name it.
const swapIsolate = Declaration(library: 'dartc:runtime', name: 'swapIsolate');
const _newKey = Declaration(library: 'dartc:runtime', name: 'newKey');

/// The functions of libraries that are written in Dart, as [isolateFunctions].
const hostFunctions = [
  openThreadHost,
  openHost,
  closeHosts,
  leaveHost,
  _newKey,
];

/// Those of libraries that [startIsolate] calls too.
const workerFunctions = [
  reapWorkers,
  Declaration(library: 'dartc:runtime', name: 'addWorker'),
];

/// What those call by names for which each library has something else, with how
/// many arguments. See [servicesOfHosts].
const _hostCalls = {
  'lockLibrary': 1,
  'unlockLibrary': 1,
  'tryLibrary': 1,
  'endAssets': 1,
  'closeResources': 0,
  'reapStarted': 0,
  'keepImageKey': 2,
};

/// What a library has for the names in the runtime: its lock, and what it calls
/// only if there is something to do.
Map<Declaration, Declaration> servicesOfHosts({
  required Declaration lock,
  required Declaration unlock,
  required Declaration tryLock,

  /// Ends what an isolate of the host has open, and if it is the last one also
  /// what all of them share. Null if they open nothing.
  required Declaration? cleanup,
  required bool hasResources,
  required bool hasHeap,

  /// Whether the library can start workers, and whether those hold its image
  /// with a key.
  required bool startsWorkers,
  required bool keepsImage,
}) => {
  for (final MapEntry(key: name, value: service) in {
    'lockLibrary': lock,
    'unlockLibrary': unlock,
    'tryLibrary': tryLock,
    'endAssets': cleanup ?? doNothing,
    'closeResources': hasResources ? closeResourcesAtExit : doNothing,
    'reapStarted': startsWorkers ? reapWorkers : doNothing,
    'keepImageKey': startsWorkers && keepsImage ? _newKey : doNothing,
  }.entries)
    Declaration(library: 'dartc:runtime', name: name): service,
  if (!hasHeap) dropHeap: doNothing,
};

const _detachThread = Declaration(library: 'libc', name: 'pthread_detach');
const _imageAt = Declaration(library: 'libc', name: 'dladdr');
final _leaveImage = windowsFunction('FreeLibraryAndExitThread');

// What only an isolate of a library has after its heap: the next isolate of the
// host and the word that leads to this one.
const _nextHost = IsolateLayout.heapPlace + _held + 16;
const _hostPlace = _nextHost + 8;

/// Whether a loader maps a library alone, so that a worker can hold it, and
/// whether the library can start workers.
typedef LibraryIsolates = ({bool isShared, bool startsWorkers});

extension on _IsolateThreads {
  ValueId _key(WordBlock b, ValueId shared, int at) =>
      b.offset(b.read(shared, at), -1);

  /// What the thread of a worker does before its code runs, and at its end.
  void _enterWorker(WordBlock b, ValueId block) {
    final shared = b.data(symbol(sharedWord));
    b.call(setThreadValue, [_key(b, shared, sharedKey), block]);
    if (library!.isShared && layout.host != .windows) {
      final image = b.read(b.read(block, isolateRecord), workerImage);
      b.call(setThreadValue, [_key(b, shared, sharedImageKey), image]);
    }
  }
}

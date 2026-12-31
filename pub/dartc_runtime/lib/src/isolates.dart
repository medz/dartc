part of '../dartc_runtime.dart';

/// What each isolate has for itself lies in one block, whose address a register
/// holds. It starts with the words from `isolateMailbox` on. The symbol is that
/// of [currentIsolate].
const isolateState = 'dartc.isolate';

/// The word of what a thread runs, once it has started, is one if another isolate
/// has asked for the end of this one.
const isolateInterruption = isolateBody;

/// What each isolate starts with, from `templateMapping` on.
const isolateTemplate = 'dartc.isolateTemplate';

/// The words that all isolates share: what the program ends with, one more than
/// the key of the threads, who waits for signals, the block, the mailbox
/// and the stack that the next isolate can have, for which macOS has the words
/// from [leftThread] on, the mailboxes that are empty and that are abandoned, and
/// the number of the last completion port of Windows.
const sharedWords = 9;

/// Those of a library, which `library_isolates.dart` has the others of.
const librarySharedWords = 16;

/// What `system/word_waits.dart` of the libraries has at [waitPlaces].
const waitPlaceBytes = 64 * 128;

const openIsolate = Declaration(library: 'dartc:runtime', name: 'openIsolate');
const closeIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'closeIsolate',
);
const _leaveIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'leaveIsolate',
);
const isolateMain = Declaration(library: 'dartc:runtime', name: 'isolateMain');
const isolateExhausted = Declaration(
  library: 'dartc:runtime',
  name: 'isolateExhausted',
);

/// Gives new memory of a size, which programs with isolates have.
const mapMemory = Declaration(library: 'dartc:runtime', name: 'mapMemory');
const _releaseIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'releaseIsolate',
);

/// The functions of isolates that are written in Dart, each before those of them
/// that it calls.
const isolateFunctions = [
  startIsolate,
  openIsolate,
  _leaveIsolate,
  closeIsolate,
  mapMemory,
];

/// What those call by the names there, with how many arguments.
final isolateSystem = <String, (Declaration, int)>{
  'mapPages': (mapPages, 6),
  'unmapPages': (unmapPages, 2),
  'protectPages': (protectPages, 3),
  'protectMemory': (Declaration(library: 'libc', name: 'mprotect'), 3),
  'cloneThread': (cloneWithPointer, 4),
  'waitOnWord': (futex, 4),
  'exitThread': (Declaration(library: 'linux', name: 'exitThread'), 1),
  'endThread': (Declaration(library: 'linux', name: 'endThread'), 2),
  'leaveThread': (Declaration(library: 'libc', name: 'pthread_exit'), 1),
  'currentThread': (currentThread, 0),
  'startAttributes': (
    Declaration(library: 'libc', name: 'pthread_attr_init'),
    1,
  ),
  'endAttributes': (
    Declaration(library: 'libc', name: 'pthread_attr_destroy'),
    1,
  ),
  'setStackBytes': (
    Declaration(library: 'libc', name: 'pthread_attr_setstacksize'),
    2,
  ),
  'setStack': (Declaration(library: 'libc', name: 'pthread_attr_setstack'), 3),
  'setDetached': (
    Declaration(library: 'libc', name: 'pthread_attr_setdetachstate'),
    2,
  ),
  'createWindowsThread': (windowsCreateThread, 6),
  'closeHandle': (windowsCloseHandle, 1),
  'exitWindowsThread': (windowsExitThread, 1),
  'holdWindowsImage': (windowsFunction('GetModuleHandleExW'), 3),
  'leaveWindowsImage': (_leaveImage, 2),
  'imageAt': (_imageAt, 2),
  'openImage': (openLibrary, 2),
  'dropHeap': (dropHeap, 0),
  'detachThread': (_detachThread, 1),
  'releaseAtUnload': (releaseAtUnload, 1),
  'watchProcess': (watchProcess, 0),
  'swapIsolate': (swapIsolate, 1),
  'createKey': (makeThreadKey, 2),
  'keepThreadValue': (setThreadValue, 2),
  'deleteThreadKey': (deleteThreadKey, 1),
  'moduleOf': (windowsFunction('GetModuleHandleW'), 1),
  'functionOf': (windowsFunction('GetProcAddress'), 2),
  for (final MapEntry(key: name, value: count) in _hostCalls.entries)
    name: (Declaration(library: 'dartc:runtime', name: name), count),
};

/// What the calls of [isolateServices] take.
final isolateCalls = {
  openIsolate: 1,
  openHost: 0,
  openThreadHost: 0,
  reapWorkers: 0,
  isUnloaded: 1,
  closeIsolate: 0,
  startIsolate: 3,
  endIsolate: 0,
  isolateMain: 1,
  _releaseIsolate: 0,
  _leaveIsolate: 0,
  isolateExhausted: 0,
};

/// What the threads of isolates run besides [isolateFunctions].
List<LirFunction> isolateServices(
  IsolateLayout layout, {
  LibraryIsolates? library,
  required SignalHost signals,
  required bool watches,
  required bool resources,

  /// Whether code names [endIsolate], as also that for an isolate of the host
  /// does, which does not get there.
  required bool ends,
  required String Function(Declaration) symbol,
}) {
  final threads = _IsolateThreads(
    layout,
    library: library,
    signals: signals,
    watches: watches,
    resources: resources,
    symbol: symbol,
  );
  return [
    if (library?.startsWorkers ?? true) threads._main(),
    if (ends) threads._finish(),
    if (watches && layout.host != .windows) threads._release(),
    if (watches) threads._exhausted(),
  ];
}

final class _IsolateThreads(
  final IsolateLayout layout, {
  required final LibraryIsolates? library,
  required final SignalHost signals,
  required final bool watches,

  /// Whether objects hold resources of C, which end with their isolate.
  required final bool resources,
  required final String Function(Declaration) symbol,
}) {
  /// What ends the thread. The signal stack goes with the block.
  Declaration get _leaving =>
      watches && layout.host != .windows ? _releaseIsolate : _leaveIsolate;

  LirFunction _main() {
    final f = WordBuilder(isolateMain), b = f.block(1);
    final given = b.parameters.single;
    final block = layout.host == .linuxKernel ? b.read(given, 0) : given;
    b
      ..add(SwapIsolate(block))
      ..write(block, isolateStackBase, b.add(FrameAddress()));
    if (library != null) _enterWorker(b, block);
    // The first isolate has set the handlers.
    if (watches && layout.host == .windows) b.call(watchStack, []);
    if (watches && layout.host != .windows) {
      _setSignalStack(b, signals, b.data(signalStack));
    }
    b
      ..add(
        CallAddress(b.read(block, isolateBody), [
          b.read(block, isolateMailbox),
        ]),
      )
      ..end = Return(b.number(0));
    return f.finish();
  }

  LirFunction _finish() {
    final f = WordBuilder(endIsolate), b = f.block();
    if (resources) b.call(closeResourcesAtExit, []);
    b.end = Return(b.call(_leaving, []));
    return f.finish();
  }

  /// The thread answers no signal on the stack that goes.
  LirFunction _release() {
    final f = WordBuilder(_releaseIsolate), b = f.block();
    final stack = b.add(StackSpace(24)), zero = b.number(0);
    final disabled = b.number(signals.linux ? 2 : 4);
    b
      ..write(stack, 0, zero)
      ..write(stack, 8, signals.linux ? disabled : zero)
      ..write(stack, 16, signals.linux ? zero : disabled)
      ..call(_alternateStack, [stack, zero])
      ..end = Return(b.call(_leaveIsolate, []));
    return f.finish();
  }

  /// Runs at the start of the exhausted stack, all frames of which are gone.
  /// What they were about to change can be in any state, so nothing of the heap
  /// is used again.
  LirFunction _exhausted() {
    final f = WordBuilder(isolateExhausted), b = f.block();
    final block = b.data(isolateState);
    b
      ..add(
        CallAddress(b.read(block, isolateAbandon), [
          b.read(block, isolateMailbox),
        ]),
      )
      ..end = Return(b.call(_leaving, []));
    return f.finish();
  }
}

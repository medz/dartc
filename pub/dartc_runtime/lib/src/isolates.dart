part of '../dartc_runtime.dart';

/// What each isolate has for itself lies in one block, whose address a register
/// holds. It starts with these words: the mailbox, which is zero for the first
/// isolate, the memory that the block is in, the frame of the thread's first
/// function, what the thread runs, what an exhausted stack runs and the stack
/// that the kernel does not free. The symbol is that of [currentIsolate].
const _isolateState = 'dartc.isolate';
const _mailbox = 0, _mapping = 8, _base = 16, _body = 24;
const _abandon = 32, _stack = 40;

/// The first values of the variables.
const bindingTemplate = 'dartc.firstBindings';

/// Makes a block for the mailbox that it gets. Zero if there is no memory.
const openIsolate = (library: 'dartc:runtime', name: 'openIsolate');

/// Ends the heap of the isolate and frees its block.
const closeIsolate = (library: 'dartc:runtime', name: 'closeIsolate');
const _isolateMain = (library: 'dartc:runtime', name: 'isolateMain');
const _isolateExhausted = (library: 'dartc:runtime', name: 'isolateExhausted');
const _releaseIsolate = (library: 'dartc:runtime', name: 'releaseIsolate');
const _endThread = (library: 'linux', name: 'endThread');

const _leaveThread = (library: 'libc', name: 'pthread_exit');
const _attributes = (library: 'libc', name: 'pthread_attr_init');
const _setStack = (library: 'libc', name: 'pthread_attr_setstacksize');
const _setDetached = (library: 'libc', name: 'pthread_attr_setdetachstate');

/// As much as the first thread has by default.
const _isolateStackBytes = 8 << 20;

/// Where each symbol is in the block of an isolate, which has [bindings] bytes
/// of variables. The block starts at a multiple of [bytes], so an address in its
/// signal stack leads to it.
final class IsolateLayout(
  final int bindings, {

  /// Whether some variable does not start with zeros.
  required final bool hasTemplate,

  /// Who starts its threads.
  required final CallbackThread host,
}) {
  static const _heapStart = 64;
  late final Map<String, int> offsets = {
    _isolateState: 0,
    caughtObject: 48,
    suspendedFrames: 56,
    heapState: _heapStart,
    callbackOwner: _heapStart + _heapStateBytes,
    bindingData: _heapStart + _heapStateBytes + 8,
    signalStack: _signalStart,
  };
  late final int _signalStart =
      (_heapStart + _heapStateBytes + 8 + bindings + 15) & -16;
  late final int bytes = 1 << (_signalStart + signalStackBytes - 1).bitLength;
}

/// What the calls of [isolateServices] take.
const isolateCalls = {
  openIsolate: 1,
  closeIsolate: 0,
  startIsolate: 3,
  endIsolate: 0,
  _isolateMain: 1,
  _releaseIsolate: 0,
  _isolateExhausted: 0,
  _create: 4,
  _leaveThread: 1,
  _attributes: 1,
  _setStack: 2,
  _setDetached: 2,
  _endThread: 2,
};

/// Starts and ends the threads of isolates.
List<LirFunction> isolateServices(
  IsolateLayout layout,
  PageServices pages, {
  required SignalHost signals,
  required bool watches,
  required bool resources,
  required String Function(Declaration) symbol,
}) {
  final threads = _IsolateThreads(
    layout,
    pages,
    signals: signals,
    watches: watches,
    symbol: symbol,
  );
  return [
    threads._open(),
    threads._start(),
    threads._main(),
    threads._end(resources: resources),
    threads._close(),
    threads._release(),
    if (watches) threads._exhausted(),
  ];
}

final class _IsolateThreads(
  final IsolateLayout layout,
  final PageServices pages, {
  required final SignalHost signals,
  required final bool watches,
  required final String Function(Declaration) symbol,
}) {
  /// New memory in the last block, or zero in the block [fail].
  (WordBlock, ValueId) _map(
    WordBuilder f,
    WordBlock b,
    int bytes,
    WordBlock fail,
  ) {
    final zero = b.number(0);
    const readable = 1, writable = 2, private = 2;
    final memory = b.call(pages.map, [
      zero,
      b.number(bytes),
      b.number(readable | writable),
      b.number(private | pages.anonymous),
      b.number(-1),
      zero,
    ]);
    final next = f.block();
    b.end = Branch(b.offset(memory, 1), next.edge(), fail.edge());
    return (next, memory);
  }

  LirFunction _open() {
    final f = WordBuilder(openIsolate), entry = f.block(1);
    final fail = f.block();
    fail.end = Return(fail.number(0));
    final (b, memory) = _map(f, entry, 2 * layout.bytes, fail);
    final block = b.add(
      AndI64(b.offset(memory, layout.bytes - 1), b.number(-layout.bytes)),
    );
    b
      ..write(block, _mailbox, entry.parameters.single)
      ..write(block, _mapping, memory);
    if (layout.hasTemplate) {
      b.call(_memcpy, [
        b.offset(block, layout.offsets[bindingData]!),
        b.add(DataAddress(bindingTemplate)),
        b.number(layout.bindings),
      ]);
    }
    b.end = Return(block);
    return f.finish();
  }

  /// Gives one if a thread runs `run` with the mailbox.
  LirFunction _start() {
    final f = WordBuilder(startIsolate), entry = f.block(3);
    final [mailbox, run, abandon] = entry.parameters;
    final open = f.block(), fail = f.block(), release = f.block();
    final done = f.block();
    fail.end = Return(fail.number(0));
    done.end = Return(done.number(1));
    final block = entry.call(openIsolate, [mailbox]);
    entry.end = Branch(block, open.edge(), fail.edge());
    open
      ..write(block, _body, run)
      ..write(block, _abandon, abandon);
    release
      ..call(_unmap, [
        release.read(block, _mapping),
        release.number(2 * layout.bytes),
      ])
      ..end = Jump(fail.edge());
    switch (layout.host) {
      case .linuxKernel:
        _launch(f, open, block, release, done);
      case .windows:
        _createWindows(open, block, release, done);
      case .darwin || .linuxHost:
        _createDetached(open, block, release, done);
    }
    return f.finish();
  }

  void _createDetached(
    WordBlock b,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final attributes = b.add(StackSpace(64)), thread = b.add(StackSpace(8));
    b
      ..call(_attributes, [attributes])
      ..call(_setStack, [attributes, b.number(_isolateStackBytes)])
      ..call(_setDetached, [attributes, b.number(signals.linux ? 1 : 2)]);
    final error = b.call(_create, [
      thread,
      attributes,
      b.add(DataAddress(symbol(_isolateMain))),
      block,
    ]);
    b.end = Branch(b.add(ZeroExtendI32(error)), release.edge(), done.edge());
  }

  void _createWindows(
    WordBlock b,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    const isReservation = 0x10000;
    final zero = b.number(0);
    final thread = b.call(_createThread, [
      zero,
      b.number(_isolateStackBytes),
      b.add(DataAddress(symbol(_isolateMain))),
      block,
      b.number(isReservation),
      zero,
    ]);
    b
      ..call(_closeHandle, [thread])
      ..end = Branch(thread, done.edge(), release.edge());
  }

  /// The top of the new stack has the word that the kernel clears at the end,
  /// when the stack may be gone.
  void _launch(
    WordBuilder f,
    WordBlock open,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final (b, stack) = _map(f, open, _isolateStackBytes, release);
    b
      ..call(protectPages, [stack, b.number(_guard), b.number(0)])
      ..write(block, _stack, stack);
    final top = b.offset(stack, _isolateStackBytes - 16);
    b.write(top, 0, block);
    final thread = b.call(_clone, [
      b.add(DataAddress(symbol(_isolateMain))),
      top,
      b.offset(top, 8),
    ]);
    final fail = f.block();
    b.end = Branch(
      b.add(SignedLessI64(thread, b.number(0))),
      fail.edge(),
      done.edge(),
    );
    fail
      ..call(_unmap, [stack, fail.number(_isolateStackBytes)])
      ..end = Jump(release.edge());
  }

  LirFunction _main() {
    final f = WordBuilder(_isolateMain), b = f.block(1);
    final given = b.parameters.single;
    final block = layout.host == .linuxKernel ? b.read(given, 0) : given;
    b
      ..add(SwapIsolate(block))
      ..write(block, _base, b.add(FrameAddress()));
    if (watches) b.call(watchStack, []);
    b
      ..add(CallAddress(b.read(block, _body), [b.read(block, _mailbox)]))
      ..end = Return(b.number(0));
    return f.finish();
  }

  LirFunction _end({required bool resources}) {
    final f = WordBuilder(endIsolate), b = f.block();
    if (resources) b.call(closeResourcesAtExit, []);
    b.end = Return(b.call(_releaseIsolate, []));
    return f.finish();
  }

  LirFunction _close() {
    final f = WordBuilder(closeIsolate), b = f.block();
    final memory = b.read(b.add(DataAddress(_isolateState)), _mapping);
    b
      ..call(disposeHeap, [])
      ..end = Return(b.call(_unmap, [memory, b.number(2 * layout.bytes)]));
    return f.finish();
  }

  /// Nothing after this uses the block or, without a C library, the stack.
  LirFunction _release() {
    final f = WordBuilder(_releaseIsolate), b = f.block();
    final block = b.add(DataAddress(_isolateState)), zero = b.number(0);
    if (watches && layout.host != .windows) {
      final stack = b.add(StackSpace(24));
      final disabled = b.number(signals.linux ? 2 : 4);
      b
        ..write(stack, 0, zero)
        ..write(stack, 8, signals.linux ? disabled : zero)
        ..write(stack, 16, signals.linux ? zero : disabled)
        ..call(_alternateStack, [stack, zero]);
    }
    final stack = b.read(block, _stack);
    b.call(closeIsolate, []);
    b.end = Return(switch (layout.host) {
      .linuxKernel => b.call(_endThread, [stack, b.number(_isolateStackBytes)]),
      .windows => b.call(_leaveWindows, [zero]),
      .darwin || .linuxHost => b.call(_leaveThread, [zero]),
    });
    return f.finish();
  }

  /// Runs at the start of the exhausted stack, all frames of which are gone.
  /// What they were about to change can be in any state, so nothing of the heap
  /// is used again.
  LirFunction _exhausted() {
    final f = WordBuilder(_isolateExhausted), b = f.block();
    final block = b.add(DataAddress(_isolateState));
    b
      ..add(CallAddress(b.read(block, _abandon), [b.read(block, _mailbox)]))
      ..end = Return(b.call(_releaseIsolate, []));
    return f.finish();
  }
}

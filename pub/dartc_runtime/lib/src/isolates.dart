part of '../dartc_runtime.dart';

/// What each isolate has for itself lies in one block, whose address a register
/// holds. It starts with these words: the mailbox, which is zero for the first
/// isolate, the memory that the block is in, the frame of the thread's first
/// function, what the thread runs, what an exhausted stack runs and the stack
/// that the system does not free. The symbol is that of [currentIsolate].
const isolateState = 'dartc.isolate';
const isolateMailbox = 0, _mapping = 8, isolateStackBase = 16, _body = 24;
const _abandon = 32, _stack = 40;

/// The word of what a thread runs, once it has started, is one if another isolate
/// has asked for the end of this one.
const isolateInterruption = _body;

/// The first values of the variables.
const bindingTemplate = 'dartc.firstBindings';

/// The words that all isolates share: what the program ends with, one more than
/// the key of the threads, who waits for signals, the block, the mailbox
/// and the stack that the next isolate can have, for which macOS has the words
/// of [_leftThread], the mailboxes that are empty and that are abandoned, and the
/// number of the last completion port of Windows.
const sharedWords = 9;

/// A library also keeps the list of allocations that outlive a mailbox.
const librarySharedWords = sharedWords + 1;
const _spareBlock = 24, _spareStack = 40;

/// What a thread of macOS says about the stack that it leaves.
const _leftThread = 0, _leftStack = 8;

/// Makes a block for the mailbox that it gets. Zero if there is no memory.
const openIsolate = Declaration(library: 'dartc:runtime', name: 'openIsolate');

/// Leaves the block and the heap of the isolate to the next one. Only one waits
/// for that, and only while its heap has the first size. All else is freed.
const closeIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'closeIsolate',
);
const _isolateMain = Declaration(library: 'dartc:runtime', name: 'isolateMain');
const isolateExhausted = Declaration(
  library: 'dartc:runtime',
  name: 'isolateExhausted',
);
const _releaseIsolate = Declaration(
  library: 'dartc:runtime',
  name: 'releaseIsolate',
);
const _endThread = Declaration(library: 'linux', name: 'endThread');
const _exitThread = Declaration(library: 'linux', name: 'exitThread');

const _leaveThread = Declaration(library: 'libc', name: 'pthread_exit');
const _attributes = Declaration(library: 'libc', name: 'pthread_attr_init');
const _setStackBytes = Declaration(
  library: 'libc',
  name: 'pthread_attr_setstacksize',
);
const _setStack = Declaration(library: 'libc', name: 'pthread_attr_setstack');
const _setDetached = Declaration(
  library: 'libc',
  name: 'pthread_attr_setdetachstate',
);
const _protect = Declaration(library: 'libc', name: 'mprotect');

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

  /// Where each thread of an executable of Linux has a word of its own, from
  /// its thread pointer on, if the program needs one.
  final int? threadWord,
}) {
  static const _heapStart = 64;
  late final Map<String, int> offsets = {
    isolateState: 0,
    caughtObject: 48,
    suspendedFrames: 56,
    heapState: _heapStart,
    callbackOwner: _heapStart + _held + 8,
    bindingData: _heapStart + _held + 16,
    signalStack: _signalStart,
  };
  late final int _signalStart = (_heapStart + _held + 16 + bindings + 15) & -16;
  late final int bytes = 1 << (_signalStart + signalStackBytes - 1).bitLength;
}

/// What the calls of [isolateServices] take.
final isolateCalls = {
  openIsolate: 1,
  joinLibraryIsolates: 0,
  disposeLibraryIsolates: 0,
  closeIsolate: 0,
  startIsolate: 3,
  endIsolate: 0,
  _isolateMain: 1,
  _releaseIsolate: 0,
  isolateExhausted: 0,
  createThread: 4,
  _leaveThread: 1,
  _attributes: 1,
  _destroyAttributes: 1,
  releaseAtUnload: 1,
  _setStackBytes: 2,
  _setStack: 3,
  _setDetached: 2,
  _protect: 3,
  joinThread: 2,
  _endThread: 2,
  _exitThread: 1,
};

/// Starts and ends the threads of isolates.
List<LirFunction> isolateServices(
  IsolateLayout layout,
  PageServices pages, {
  bool library = false,
  required SignalHost signals,
  required bool watches,
  required bool resources,
  required String Function(Declaration) symbol,
}) {
  final threads = _IsolateThreads(
    layout,
    pages,
    library: library,
    signals: signals,
    watches: watches,
    symbol: symbol,
  );
  return [
    threads._open(),
    threads._start(),
    threads._main(),
    threads._finish(resources: resources),
    threads._close(),
    threads._release(),
    if (library) ...[threads._joinChildren(), threads._disposeLibrary()],
    if (watches) threads._exhausted(),
  ];
}

final class _IsolateThreads(
  final IsolateLayout layout,
  final PageServices pages, {
  required final bool library,
  required final SignalHost signals,
  required final bool watches,
  required final String Function(Declaration) symbol,
}) {
  /// New memory in the last block, or zero in the block [fail].
  (WordBlock, ValueId) mapPages(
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
    b.branch(b.offset(memory, 1), next, fail);
    return (next, memory);
  }

  LirFunction _open() {
    final f = WordBuilder(openIsolate), entry = f.block(1);
    final claim = f.block(), clear = f.block(), map = f.block();
    final fail = f.block(), b = f.block(2);
    fail.end = Return(fail.number(0));
    final shared = entry.data(symbol(sharedWord));
    final spare = entry.read(shared, _spareBlock);
    entry.branch(spare, claim, map);
    final claimed = claim.call(compareExchange, [
      claim.offset(shared, _spareBlock),
      spare,
      claim.number(0),
    ]);
    claim.branch(claim.equal(claimed, spare), clear, map);
    const held = IsolateLayout._heapStart + _held;
    final mapping = clear.read(spare, _mapping);
    final heap = clear.read(spare, held);
    clear
      ..call(fillBytes, [
        spare,
        clear.number(0),
        clear.number(layout._signalStart),
      ])
      ..write(spare, held, heap)
      ..end = Jump(b.edge([spare, mapping]));
    final (mapped, memory) = mapPages(f, map, 2 * layout.bytes, fail);
    mapped.jump(b, [
      mapped.both(
        mapped.offset(memory, layout.bytes - 1),
        mapped.number(-layout.bytes),
      ),
      memory,
    ]);
    final block = b.parameters.first;
    b
      ..write(block, isolateMailbox, entry.parameters.single)
      ..write(block, _mapping, b.parameters.last);
    if (layout.hasTemplate) {
      b.call(moveBytes, [
        b.offset(block, layout.offsets[bindingData]!),
        b.data(bindingTemplate),
        b.number(layout.bindings),
      ]);
    }
    if (pages.release case final release?) {
      final register = f.block(), done = f.block();
      b.branch(entry.parameters.single, done, register);
      register.branch(
        register.status(releaseAtUnload, [register.data(release)]),
        fail,
        done,
      );
      done.end = Return(block);
    } else {
      b.end = Return(block);
    }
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
    entry.branch(block, open, fail);
    open.write(block, _body, run);
    release
      ..call(unmapPages, [
        release.read(block, _mapping),
        release.number(2 * layout.bytes),
      ])
      ..end = Jump(fail.edge());
    if (library) {
      _startChild(f, open, block, release, done);
      return f.finish();
    }
    open.write(block, _abandon, abandon);
    switch (layout.host) {
      case .linuxKernel:
        _launch(f, open, block, release, done);
      case .darwin:
        _createJoined(f, open, block, release, done);
      case .windows:
        _createWindows(open, block, release, done, null);
      case .linuxHost:
        _createHost(open, block, release, done, null);
    }
    return f.finish();
  }

  void _createHost(
    WordBlock b,
    ValueId block,
    WordBlock release,
    WordBlock done,
    ValueId? node,
  ) {
    final attributes = b.add(StackSpace(64)),
        thread = node ?? b.add(StackSpace(8));
    b
      ..call(_attributes, [attributes])
      ..call(_setStackBytes, [attributes, b.number(_isolateStackBytes)]);
    if (node == null) b.call(_setDetached, [attributes, b.number(1)]);
    final status = _createThreadOf(b, thread, attributes, block);
    if (node != null) b.call(_destroyAttributes, [attributes]);
    b.branch(status, release, done);
  }

  /// Not zero if there is no thread.
  ValueId _createThreadOf(
    WordBlock b,
    ValueId thread,
    ValueId attributes,
    ValueId block,
  ) => b.add(
    ZeroExtendI32(
      b.call(createThread, [
        thread,
        attributes,
        b.data(symbol(_isolateMain)),
        block,
      ]),
    ),
  );

  /// The system maps and unmaps a stack of this size for longer than it takes to
  /// start the thread, so the thread gets one that another has left.
  void _createJoined(
    WordBuilder f,
    WordBlock open,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final (b, stack) = _takeStack(f, open, release, _protect, (left, spare) {
      final stack = left.read(spare, _leftStack);
      left.call(joinThread, [left.read(spare, _leftThread), left.number(0)]);
      return (left, stack);
    });
    b.write(block, _stack, stack);
    final attributes = b.add(StackSpace(64)), thread = b.add(StackSpace(8));
    b
      ..call(_attributes, [attributes])
      ..call(_setStack, [attributes, stack, b.number(_isolateStackBytes)]);
    final fail = _freeStack(f, stack, release);
    b.branch(_createThreadOf(b, thread, attributes, block), fail, done);
  }

  /// The stack that a thread left, once [leave] has waited for its end in the
  /// block that it gets, or a new one. Goes on in the block that this gives.
  (WordBlock, ValueId) _takeStack(
    WordBuilder f,
    WordBlock open,
    WordBlock fail,
    Declaration protect,
    (WordBlock, ValueId) Function(WordBlock, ValueId spare) leave,
  ) {
    final take = f.block(), left = f.block(), map = f.block();
    final b = f.block(1);
    final shared = open.data(symbol(sharedWord));
    final spare = open.read(shared, _spareStack);
    open.branch(spare, take, map);
    final taken = take.call(compareExchange, [
      take.offset(shared, _spareStack),
      spare,
      take.number(0),
    ]);
    take.branch(take.equal(taken, spare), left, map);
    final (free, stack) = leave(left, spare);
    free.jump(b, [stack]);
    final (mapped, memory) = mapPages(f, map, _isolateStackBytes, fail);
    mapped
      ..call(protect, [
        memory,
        mapped.number(workerGuardBytes),
        mapped.number(0),
      ])
      ..end = Jump(b.edge([memory]));
    return (b, b.parameters.single);
  }

  /// Unmaps the [stack] that got no thread.
  WordBlock _freeStack(WordBuilder f, ValueId stack, WordBlock release) {
    final b = f.block();
    b
      ..call(unmapPages, [stack, b.number(_isolateStackBytes)])
      ..end = Jump(release.edge());
    return b;
  }

  void _createWindows(
    WordBlock b,
    ValueId block,
    WordBlock release,
    WordBlock done,
    ValueId? node,
  ) {
    const isReservation = 0x10000;
    final zero = b.number(0);
    final thread = b.call(windowsCreateThread, [
      zero,
      b.number(_isolateStackBytes),
      b.data(symbol(_isolateMain)),
      block,
      b.number(isReservation),
      zero,
    ]);
    if (node == null) {
      b.call(windowsCloseHandle, [thread]);
    } else {
      b.write(node, 0, thread);
    }
    b.branch(thread, done, release);
  }

  /// The top of the new stack has the word that the kernel clears at the end,
  /// when the stack may be gone. What a C library would set up for the word of
  /// the thread lies right below: the thread pointer of x64 points to itself.
  void _launch(
    WordBuilder f,
    WordBlock open,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final (b, stack) = _takeStack(f, open, release, protectPages, (
      left,
      spare,
    ) {
      // The thread that left it may still run on it.
      final waits = f.block(), free = f.block();
      final word = left.offset(spare, _isolateStackBytes - 8);
      final thread = left.load(word, .word32);
      left.branch(thread, waits, free);
      sleepOnWord(f, waits, word, thread, left.edge(), shared: true);
      return (free, spare);
    });
    b.write(block, _stack, stack);
    final word = b.offset(stack, _isolateStackBytes - 8);
    final main = b.data(symbol(_isolateMain));
    final ValueId thread;
    if (layout.threadWord case final at?) {
      final top = b.offset(stack, _isolateStackBytes - 48);
      final pointer = b.offset(top, 16);
      b
        ..write(top, 0, block)
        ..write(pointer, 0, pointer)
        ..write(pointer, at, b.number(0));
      thread = b.call(cloneWithPointer, [main, top, word, pointer]);
    } else {
      final top = b.offset(stack, _isolateStackBytes - 16);
      b.write(top, 0, block);
      thread = b.call(cloneThread, [main, top, word]);
    }
    b.fork(
      b.less(thread, b.number(0)),
      _freeStack(f, stack, release).edge(),
      done.edge(),
    );
  }

  LirFunction _main() {
    final f = WordBuilder(_isolateMain), b = f.block(1);
    final given = b.parameters.single;
    final block = layout.host == .linuxKernel ? b.read(given, 0) : given;
    b
      ..add(SwapIsolate(block))
      ..write(block, isolateStackBase, b.add(FrameAddress()));
    // The first isolate has set the handlers.
    if (watches && layout.host == .windows) b.call(watchStack, []);
    if (watches && layout.host != .windows) {
      _setSignalStack(b, signals, b.data(signalStack));
    }
    b
      ..add(CallAddress(b.read(block, _body), [b.read(block, isolateMailbox)]))
      ..end = Return(b.number(0));
    return f.finish();
  }

  LirFunction _finish({required bool resources}) {
    final f = WordBuilder(endIsolate), b = f.block();
    if (resources) b.call(closeResourcesAtExit, []);
    b.end = Return(b.call(_releaseIsolate, []));
    return f.finish();
  }

  LirFunction _close() {
    final f = WordBuilder(closeIsolate), b = f.block();
    final leave = f.block(), free = f.block(), done = f.block();
    final block = b.data(isolateState);
    final heap = b.data(heapState);
    // A heap without roots has a limit alone.
    final used = b.larger(
      b.larger(b.read(heap, _end), b.read(heap, _limit)),
      b.former(heap),
    );
    b.branch(b.less(b.offset(b.read(heap, _held), _chunk), used), free, leave);
    final other = leave.call(compareExchange, [
      leave.offset(leave.data(symbol(sharedWord)), _spareBlock),
      leave.number(0),
      block,
    ]);
    leave.branch(other, free, done);
    done.end = Return(done.number(0));
    final memory = free.read(block, _mapping);
    free
      ..call(dropHeap, [])
      ..end = Return(
        free.call(unmapPages, [memory, free.number(2 * layout.bytes)]),
      );
    return f.finish();
  }

  /// Nothing after this uses the block or, on Linux without a C library, the
  /// stack.
  LirFunction _release() {
    final f = WordBuilder(_releaseIsolate), b = f.block();
    final block = b.data(isolateState), zero = b.number(0);
    if (watches && layout.host != .windows) {
      final stack = b.add(StackSpace(24));
      final disabled = b.number(signals.linux ? 2 : 4);
      b
        ..write(stack, 0, zero)
        ..write(stack, 8, signals.linux ? disabled : zero)
        ..write(stack, 16, signals.linux ? zero : disabled)
        ..call(_alternateStack, [stack, zero]);
    }
    if (library) {
      b.call(joinLibraryIsolates, []);
      final node = b.read(block, _abandon);
      b.add(ReleaseWord(b.offset(node, _finished), b.number(1)));
    }
    final stack = b.read(block, _stack);
    b.call(closeIsolate, []);
    if (layout.host == .linuxKernel) {
      _leaveStack(f, b, stack);
      return f.finish();
    }
    if (!library && layout.host == .darwin) {
      _leaveJoined(f, b, stack);
      return f.finish();
    }
    b.end = Return(
      b.call(layout.host == .windows ? windowsExitThread : _leaveThread, [
        zero,
      ]),
    );
    return f.finish();
  }

  /// Ends the thread. The next one can have its [stack] after joining this. A
  /// thread that waited for that until now is joined here, since no thread can
  /// free the stack that it runs on.
  void _leaveJoined(WordBuilder f, WordBlock b, ValueId stack) {
    final swap = f.block(), check = f.block(), free = f.block();
    final leave = f.block();
    // In a frame that lasts as long as the thread, and in memory after it.
    final left = b.add(StackSpace(16));
    b
      ..write(left, _leftThread, b.call(currentThread, []))
      ..write(left, _leftStack, stack)
      ..end = Jump(swap.edge());
    final shared = swap.offset(swap.data(symbol(sharedWord)), _spareStack);
    final other = swap.read(shared, 0);
    final found = swap.call(compareExchange, [shared, other, left]);
    swap.branch(swap.equal(found, other), check, swap);
    check.branch(other, free, leave);
    final thread = free.read(other, _leftThread);
    final memory = free.read(other, _leftStack);
    free
      ..call(joinThread, [thread, free.number(0)])
      ..call(unmapPages, [memory, free.number(_isolateStackBytes)])
      ..end = Jump(leave.edge());
    leave
      ..call(_leaveThread, [leave.number(0)])
      ..end = Return(leave.number(0));
  }

  /// Ends the thread. The next one can have its [stack] unless one waits for
  /// that already.
  void _leaveStack(WordBuilder f, WordBlock b, ValueId stack) {
    final leave = f.block(), free = f.block();
    final other = b.call(compareExchange, [
      b.offset(b.data(symbol(sharedWord)), _spareStack),
      b.number(0),
      stack,
    ]);
    b.branch(other, free, leave);
    leave.end = Return(leave.call(_exitThread, [leave.number(0)]));
    free.end = Return(
      free.call(_endThread, [stack, free.number(_isolateStackBytes)]),
    );
  }

  /// Runs at the start of the exhausted stack, all frames of which are gone.
  /// What they were about to change can be in any state, so nothing of the heap
  /// is used again.
  LirFunction _exhausted() {
    final f = WordBuilder(isolateExhausted), b = f.block();
    final block = b.data(isolateState);
    b
      ..add(
        CallAddress(b.read(block, _abandon), [b.read(block, isolateMailbox)]),
      )
      ..end = Return(b.call(_releaseIsolate, []));
    return f.finish();
  }
}

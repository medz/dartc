part of '../dartc_runtime.dart';

const suspendedFrames = 'dartc.suspended';
// The link is zero or a word-aligned frame until the image releases its heap.
const releasedFrames = -1;
const suspendNative = (library: 'dartc:runtime', name: 'suspendNative');
const resumeNative = (library: 'dartc:runtime', name: 'resumeNative');

/// The return PC selects the map of the calling Dart frame. Copy that pair
/// into the caller's record while both frames are live. Each frame on the
/// suspended segment holds its roots in slots, so the collector never
/// needs to follow a native frame or reconstruct a register across C.
LirFunction nativeExit() {
  final f = WordBuilder(suspendNative);
  final b = f.block(1);
  final record = b.parameters.single;
  final top = b.add(DataAddress(suspendedFrames));
  final previous = b.read(top, 0);
  final frame = b.add(FrameAddress());
  b
    ..write(record, 0, previous)
    ..write(record, 8, b.read(frame, 0))
    ..write(record, 16, b.read(frame, 8))
    ..write(top, 0, b.offset(record, 8))
    ..end = Return(previous);
  return f.finish();
}

const callbackState = 'dartc.callbacks';
const callbackRoots = 'dartc.callbackRoots';
const callbackScalars = 'dartc.callbackScalars';
const callbackInbox = 'dartc.inbox';
const currentThread = (library: 'libc', name: 'pthread_self');
const sameThread = (library: 'libc', name: 'pthread_equal');
const _pause = (library: 'libc', name: 'pause');

/// A System V process can use its thread pointer only after its host
/// initialized TLS. A kernel entry has neither a loader nor a TCB.
enum CallbackThread() {
  darwin,
  linuxHost,
  linuxKernel;

  bool get linux => this != darwin;

  WordOp get identity => switch (this) {
    darwin => CallDirect(currentThread, []),
    linuxHost => ThreadPointer(),
    linuxKernel => CallDirect(linuxThreadId, []),
  };
}

// The low bit of each registration contributes to the active count.
// Quiet (2) and closed (0) handles contribute nothing. Only the owner
// changes registrations or follows a managed reference.
const _thread = 0, _active = 8;
// With one site the low bit is already the entire active count.
int _flags(int sites) => sites == 1 ? _active : _active + 8;
int callbackBytes(int sites) => _flags(sites) + 8 * sites;

ValueId _root(WordBlock b, ValueId index) =>
    b.advance(b.add(DataAddress(callbackRoots)), index, 8);

LirFunction _registration(Declaration op, int sites, {required bool captures}) {
  final f = WordBuilder(op);
  final b = f.block(libraryServices[op]!);
  final index = b.parameters.first;
  final data = b.add(DataAddress(callbackState));
  final slot = sites == 1 ? data : b.advance(data, index, 8);
  final flags = _flags(sites);
  final zero = b.number(0), one = b.number(1);
  if (op == openCallback) {
    if (sites > 1) {
      b.write(data, _active, b.add(AddI64(b.read(data, _active), one)));
    }
    b.write(slot, flags, one);
    if (captures) b.write(_root(b, index), 0, b.parameters.last);
    b.end = Return(zero);
    return f.finish(signature: const CallSignature(references: {1}));
  }

  late final previous = b.read(slot, flags);
  late final held = b.add(AndI64(previous, one));
  if (op == callbackKeepsAlive) {
    b.end = Return(held);
    return f.finish();
  }
  var next = zero, keep = zero;
  if (op == keepCallbackAlive) {
    keep = b.add(SelectI64(previous, b.parameters.last, zero));
    final flag = b.add(SelectI64(keep, one, b.number(2)));
    next = b.add(SelectI64(previous, flag, zero));
  }
  if (sites > 1) {
    final rest = b.add(SubI64(b.read(data, _active), held));
    b.write(
      data,
      _active,
      op == keepCallbackAlive ? b.add(AddI64(rest, keep)) : rest,
    );
  }
  b.write(slot, flags, next);
  // A local registration may reuse its slot. Each listener site opens
  // once in main. Its environment belongs to the consumer until the
  // last drain, even if a producer is preempted before its first ticket.
  if (captures && op == closeCallback) b.write(_root(b, index), 0, zero);
  b.end = Return(zero);
  return f.finish();
}

LirFunction _environment() {
  final f = WordBuilder(callbackContext), b = f.block(1);
  b.end = Return(b.add(LoadReference(_root(b, b.parameters.single))));
  return f.finish(signature: _returnsReference);
}

// Only the owner waits on the condition. Each block has a link and an
// end pointer. Payloads have an extra destination word for shared inboxes.
const _front = 112, _back = 120, _issued = 128, _serving = 136;
const callbackInboxBytes = _serving + 8;
const _messages = 16;
const _poll = (library: 'libc', name: 'ppoll');
const linuxCallbackCalls = {linuxThreadId: 0, _map: 6, _unmap: 2};

// A Linux message block is private to this inbox, even when the foreign
// code passes pointers allocated by its own allocator. Use all of the
// minimum page already charged to each mapping.
int _batchBytes(bool linux) => linux ? 4096 : 256;

/// Order publishers and the owner's final drain.
/// A publisher keeps its place across contention and queue growth. Only
/// earlier tickets can delay this one. Every holder hands off before
/// acquiring the condition mutex or running Dart.
(WordBlock, ReleaseWord) _takeTurn(
  WordBuilder f,
  WordBlock entry,
  ValueId inbox,
) {
  final ticket = entry.call(nextTicket, [entry.offset(inbox, _issued)]);
  final serving = entry.offset(inbox, _serving);
  final release = ReleaseWord(serving, entry.offset(ticket, 1));
  final poll = f.block(), ready = f.block(), wait = f.block();
  entry.end = Jump(poll.edge());
  final turn = poll.add(AcquireWord(serving));
  poll.end = Branch(
    poll.add(EqualI64(turn, ticket)),
    ready.edge(),
    wait.edge(),
  );
  wait
    ..cold = true
    ..add(SpinHint())
    ..end = Jump(poll.edge());
  return (ready, release);
}

LirFunction postMessage({required bool linux, Declaration? sender}) {
  final single = sender != null;
  final f = WordBuilder(sender ?? postCallback);
  final b = f.block(single ? 1 : 2);
  final inbox = b.add(DataAddress(callbackInbox));
  final (begin, release) = _takeTurn(f, b, inbox);
  final check = f.block(), write = f.block(2);
  final grow = f.block(), link = f.block(), failed = f.block();
  for (final block in [grow, link, failed]) {
    block.cold = true;
  }
  final last = begin.read(inbox, _back);
  begin.end = Branch(last, check.edge(), grow.edge());
  final cursor = check.read(last, 8);
  final limit = check.add(
    EqualI64(cursor, check.offset(last, _batchBytes(linux))),
  );
  check.end = Branch(limit, grow.edge(), write.edge([cursor, last]));
  final bytes = grow.number(_batchBytes(linux));
  final fresh = linux
      ? _mapPrivate(grow, bytes)
      : grow.call(nativeAllocate, [bytes]);
  grow.end = Branch(
    linux ? grow.offset(fresh, 1) : fresh,
    link.edge(),
    failed.edge(),
  );
  failed.end = Return(failed.call(abortProcess, []));
  final target = link.add(SelectI64(last, last, link.offset(inbox, _front)));
  link
    ..write(fresh, 0, link.number(0))
    ..write(target, 0, fresh)
    ..write(inbox, _back, fresh)
    ..end = Jump(write.edge([link.offset(fresh, _messages), fresh]));
  final [at, block] = write.parameters;
  write.write(at, 0, b.parameters.first);
  if (!single) write.write(at, 8, b.parameters.last);
  write.write(block, 8, write.offset(at, single ? 8 : 16));
  write.add(release);

  // The owner holds the mutex from its empty check through the wait.
  // A first publisher must acquire it before signalling, after handoff.
  final done = f.block(), signal = f.block();
  write.end = Branch(last, done.edge(), signal.edge());
  done.end = Return(done.number(0));
  signal
    ..cold = true
    ..lock(inbox);
  if (linux) {
    signal.wake(inbox, _ready, limit: signal.number(1));
  } else {
    signal.call(_signal, [signal.offset(inbox, _ready)]);
  }
  signal.end = Return(signal.call(_mutexUnlock, [inbox]));
  return f.finish();
}

List<LirFunction> callbackServices(
  int sites,
  bool Function(Declaration) used, {
  required bool linux,
}) {
  final captures = used(callbackContext);
  return [
    for (final op in [
      openCallback,
      closeCallback,
      closeListener,
      callbackKeepsAlive,
      keepCallbackAlive,
    ])
      if (used(op)) _registration(op, sites, captures: captures),
    if (captures) _environment(),
    if (used(postCallback)) postMessage(linux: linux),
  ];
}

WordBlock startCallbacks(
  WordBuilder f,
  WordBlock b, {
  required CallbackThread thread,
  required bool local,
  required bool listeners,
}) {
  if (local) {
    b.write(b.add(DataAddress(callbackState)), _thread, b.add(thread.identity));
  }
  // The Linux inbox starts with an unlocked word and an empty wait chain.
  if (!listeners || thread.linux) return b;
  final inbox = b.add(DataAddress(callbackInbox));
  final zero = b.number(0);
  final init = f.block(), failed = f.block(), ready = f.block();
  b.end = Branch(
    b.status(_mutexInit, [inbox, zero]),
    failed.edge(),
    init.edge(),
  );
  init.end = Branch(
    init.status(_condInit, [init.offset(inbox, _ready), zero]),
    failed.edge(),
    ready.edge(),
  );
  failed
    ..cold = true
    ..end = Return(failed.call(abortProcess, []));
  return ready;
}

/// Only the owner calls this private entry with a nonempty block. Each
/// normal return advances to the next payload, even after self-close.
MirFunction deliverBatch(MirFunction action) {
  const word = ForeignStorage(.unsigned, 8);
  var id = action.valueLimit;
  ValueId fresh() => ValueId(id++);
  final base = fresh(), start = fresh(), end = fresh(), step = fresh();
  final cursor = fresh(), arg = fresh(), next = fresh(), last = fresh();
  final zero = fresh(), baseItem = fresh();
  final entry = BlockId(action.blockLimit);
  final item = BlockId(entry.index + 1);
  final advance = BlockId(entry.index + 2), done = BlockId(entry.index + 3);
  return action.withBlocks([
    BasicBlock(
      entry,
      [base],
      [
        (end, ForeignRead(base, 8, word)),
        (start, IntLiteral(_messages)),
        (step, IntLiteral(8)),
        (cursor, IntAdd(base, start)),
      ],
      Jump(Edge(item, [cursor])),
    ),
    BasicBlock(
      item,
      [baseItem],
      [(arg, ForeignRead(baseItem, 0, word))],
      Jump(Edge(action.blocks.first.id, [arg])),
    ),
    for (final b in action.blocks)
      if (b.end is Return)
        BasicBlock(
          b.id,
          b.parameters,
          b.definitions,
          Jump(Edge(advance)),
          cold: b.cold,
        )
      else
        b,
    if (action.blocks.any((b) => b.end is Return)) ...[
      BasicBlock(advance, [], [
        (next, IntAdd(baseItem, step)),
        (last, WordEquals(next, end)),
      ], Branch(last, Edge(done), Edge(item, [next]))),
      BasicBlock(done, [], [(zero, IntLiteral(0))], Return(zero)),
    ],
  ]);
}

void _waitForSignal(WordBlock wait, bool linux) {
  if (linux) {
    // AArch64 has no pause syscall. An infinite ppoll without descriptors
    // waits for a signal on both ABIs and leaves the signal mask alone.
    final zero = wait.number(0);
    wait.call(_poll, [zero, zero, zero, zero, wait.number(8)]);
  } else {
    wait.call(_pause, []);
  }
}

WordBlock receiveCallbacks(
  WordBuilder f,
  WordBlock b, {
  required int sites,
  required bool linux,
  required bool listeners,
  required Declaration? single,
}) {
  final data = b.add(DataAddress(callbackState));
  ValueId active(WordBlock at) {
    final state = at.read(data, _active);
    return sites == 1 ? at.add(AndI64(state, at.number(1))) : state;
  }

  if (!listeners) {
    final poll = f.block(), wait = f.block(), done = f.block();
    b.end = Jump(poll.edge());
    poll.end = Branch(active(poll), wait.edge(), done.edge());
    _waitForSignal(wait, linux);
    wait.end = Jump(poll.edge());
    return done;
  }
  final inbox = b.add(DataAddress(callbackInbox));
  final lock = f.block(), poll = f.block();
  final zero = b.number(0);
  b.end = Jump(lock.edge());
  lock
    ..lock(inbox)
    ..end = Jump(poll.edge());
  final (detach, release) = _takeTurn(f, poll, inbox);
  final head = detach.read(inbox, _front);
  // Return a complete block chain to its sole reader. No allocation,
  // wait for a message or Dart call keeps the owner's turn here.
  final empty = f.block(), wait = f.block(), done = f.block();
  final batch = f.block(1);
  detach
    ..write(inbox, _front, zero)
    ..write(inbox, _back, zero)
    ..add(release)
    ..end = Branch(head, batch.edge([head]), empty.edge());
  final last = f.block();
  empty.end = Branch(active(empty), wait.edge(), last.edge());
  // An empty turn can itself have a publisher waiting behind it. Only
  // a stable issued count lets the owner stop without another drain.
  final issued = last.add(AcquireWord(last.offset(inbox, _issued)));
  last.end = Branch(
    last.add(EqualI64(issued, release.value)),
    done.edge(),
    poll.edge(),
  );
  wait
    ..wait(inbox, _ready)
    ..end = Jump(poll.edge());
  done.unlock(inbox);
  final take = f.block(1);
  batch
    ..unlock(inbox)
    ..end = Jump(take.edge(batch.parameters));
  final block = take.parameters.single;
  final next = take.read(block, 0);
  final finish = f.block();
  if (single != null) {
    take
      ..add(CallDirect(single, [block], collects: true))
      ..end = Jump(finish.edge());
  } else {
    _deliver(f, take, block, finish);
  }
  if (linux) {
    finish.call(_unmap, [block, finish.number(_batchBytes(linux))]);
  } else {
    finish.call(nativeFree, [block]);
  }
  finish.end = Branch(next, take.edge([next]), lock.edge());
  return done;
}

void _deliver(WordBuilder f, WordBlock take, ValueId block, WordBlock finish) {
  final item = f.block(1);
  final end = take.read(block, 8);
  take.end = Jump(item.edge([take.offset(block, _messages)]));
  final cursor = item.parameters.single;
  final argument = item.read(cursor, 0);
  final action = item.read(cursor, 8);
  item.add(CallAddress(action, [argument], collects: true));
  final next = item.offset(cursor, 16);
  item.end = Branch(
    item.add(UnsignedLessI64(next, end)),
    item.edge([next]),
    finish.edge(),
  );
}

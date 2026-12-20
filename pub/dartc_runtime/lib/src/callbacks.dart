part of '../dartc_runtime.dart';

const suspendedFrames = 'dartc.suspended';
// The link is zero or a word-aligned frame until the image releases its heap.
const releasedFrames = -1;
const nativeExitScope = 'dartc:exit';

/// A collecting native call splits the Dart stack into segments. The first
/// frame saves the complete preserved register bank. The next one publishes
/// its caller's FP and return PC, so the collector resumes at that save map
/// without ever following a C frame. Neither service holds managed arguments.
List<LirFunction> nativeExit(Declaration exit, int arity) {
  final invoke = (library: 'dartc:invoke', name: exit.name);
  final save = WordBuilder(exit), call = WordBuilder(invoke);
  final caller = save.block(arity), transfer = call.block(arity);
  final link = caller.add(DataAddress(suspendedFrames));
  final previous = caller.read(link, 0);
  final result = caller.add(
    CallDirect(invoke, caller.parameters, collects: true, capture: null),
  );
  caller.write(link, 0, previous);
  caller.end = Return(result);

  final top = transfer.add(DataAddress(suspendedFrames));
  final record = transfer.add(StackSpace(24));
  final frame = transfer.add(FrameAddress());
  transfer
    ..write(record, 0, transfer.read(top, 0))
    ..write(record, 8, transfer.read(frame, 0))
    ..write(record, 16, transfer.read(frame, 8))
    ..write(top, 0, transfer.offset(record, 8))
    ..end = Return(
      transfer.add(
        CallAddress(
          transfer.parameters.first,
          transfer.parameters.skip(1),
          abi: const CallSignature(),
        ),
      ),
    );
  return [save.finish(), call.finish()];
}

const callbackState = 'dartc.callbacks';
const callbackRoots = 'dartc.callbackRoots';
const callbackScalars = 'dartc.callbackScalars';
const callbackInbox = 'dartc.inbox';
const currentThread = (library: 'libc', name: 'pthread_self');
const sameThread = (library: 'libc', name: 'pthread_equal');
const _pause = (library: 'libc', name: 'pause');

WordOp threadIdentity({required bool systemV}) =>
    systemV ? ThreadPointer() : CallDirect(currentThread, []);

// The low bit of each registration contributes to the active count. A
// quiet registration (2) still owns its context, a closed one (0) does not.
// Only the owner changes registrations or follows a managed reference.
const _thread = 0, _active = 8, _flags = 16;
int callbackBytes(int count) => _flags + 8 * count;

ValueId _root(WordBlock b, ValueId index) =>
    b.advance(b.add(DataAddress(callbackRoots)), index, 8);

LirFunction _registration(
  Declaration op, {
  required bool captures,
  required bool listeners,
}) {
  final f = WordBuilder(op);
  final b = f.block(libraryServices[op]!);
  final index = b.parameters.first;
  final data = b.add(DataAddress(callbackState));
  final slot = b.advance(data, index, 8);
  final zero = b.number(0), one = b.number(1);
  final count = b.read(data, _active);
  if (op == openCallback) {
    b.write(data, _active, b.add(AddI64(count, one)));
    b.write(slot, _flags, one);
    if (captures) b.write(_root(b, index), 0, b.parameters.last);
    b.end = Return(zero);
    return f.finish(signature: const CallSignature(references: {1}));
  }

  final previous = b.read(slot, _flags);
  final held = b.add(AndI64(previous, one));
  if (op == callbackKeepsAlive) {
    b.end = Return(held);
    return f.finish();
  }
  var remaining = b.add(SubI64(count, held));
  if (op == keepCallbackAlive) {
    final keep = b.add(SelectI64(previous, b.parameters.last, zero));
    final flag = b.add(SelectI64(keep, one, b.number(2)));
    b.write(slot, _flags, b.add(SelectI64(previous, flag, zero)));
    remaining = b.add(AddI64(remaining, keep));
  } else {
    b.write(slot, _flags, zero);
    if (captures && listeners && op == closeListener) {
      // Enqueue the release after all accepted calls, including the
      // remainder of a batch already taken by the owner.
      final release = f.block(), done = f.block();
      b.write(data, _active, remaining);
      b.end = Branch(previous, release.edge(), done.edge());
      release.end = Return(release.call(postCallback, [index, zero]));
      done.end = Return(zero);
      return f.finish();
    }
    if (captures) b.write(_root(b, index), 0, zero);
  }
  b.write(data, _active, remaining);
  b.end = Return(zero);
  return f.finish();
}

LirFunction _environment() {
  final f = WordBuilder(callbackContext), b = f.block(1);
  b.end = Return(b.add(LoadReference(_root(b, b.parameters.single))));
  return f.finish(signature: _returnsReference);
}

// The inbox holds a mutex and condition, an atomic ownership word and
// the first and last message blocks. Each block has a link and an end
// pointer. Payloads use one word, plus a destination for shared inboxes.
const _front = 112, _back = 120, _gate = 128;
const callbackInboxBytes = _gate + 8;
const _batchBytes = 256, _messages = 16;

/// Only the mutex holder retries. A competing fast append cannot allocate,
/// block or enter Dart. Each such append takes a slot until the block is
/// full. Only the mutex holder can detach a block or add another one.
void _claimInbox(WordBuilder f, WordBlock retry, ValueId gate, Edge held) {
  final wait = f.block();
  final busy = retry.call(claimWord, [gate]);
  retry.end = Branch(busy, wait.edge(), held);
  wait
    ..cold = true
    ..add(SpinHint())
    ..end = Jump(retry.edge());
}

/// A producer that can append without growing needs only a word exchange
/// and a release store. On contention or growth take the mutex first and
/// recheck both pointers, since the owner may already have detached them.
LirFunction postMessage({Declaration? sender}) {
  final single = sender != null;
  final f = WordBuilder(sender ?? postCallback);
  final b = f.block(single ? 1 : 2);
  final inbox = b.add(DataAddress(callbackInbox));
  final gate = b.offset(inbox, _gate);
  final begin = f.block(1), check = f.block(), write = f.block(2);
  final grow = f.block(), link = f.block(), failed = f.block();
  final full = f.block(), drop = f.block(), lock = f.block(), retry = f.block();
  for (final block in [grow, link, failed, full, drop, lock, retry]) {
    block.cold = true;
  }
  final busy = b.call(claimWord, [gate]);
  b.end = Branch(busy, lock.edge(), begin.edge([b.number(0)]));
  final locked = begin.parameters.single;
  final last = begin.read(inbox, _back);
  begin.end = Branch(last, check.edge(), full.edge());
  final cursor = check.read(last, 8);
  final limit = check.add(EqualI64(cursor, check.offset(last, _batchBytes)));
  check.end = Branch(limit, full.edge(), write.edge([last, cursor]));
  full.end = Branch(locked, grow.edge(), drop.edge());
  drop
    ..add(ReleaseWord(gate))
    ..end = Jump(lock.edge());
  lock
    ..lock(inbox)
    ..end = Jump(retry.edge());
  _claimInbox(f, retry, gate, begin.edge([retry.number(1)]));
  final fresh = grow.call(nativeAllocate, [grow.number(_batchBytes)]);
  grow.end = Branch(fresh, link.edge(), failed.edge());
  failed.end = Return(failed.call(abortProcess, []));
  final target = link.add(SelectI64(last, last, link.offset(inbox, _front)));
  link
    ..write(fresh, 0, link.number(0))
    ..write(target, 0, fresh)
    ..write(inbox, _back, fresh)
    ..end = Jump(write.edge([fresh, link.offset(fresh, _messages)]));
  final [block, at] = write.parameters;
  write.write(at, 0, b.parameters.first);
  if (!single) write.write(at, 8, b.parameters.last);
  write.write(block, 8, write.offset(at, single ? 8 : 16));
  write.add(ReleaseWord(gate));

  // Only the owner waits on the condition. Adding the first message
  // always needs the mutex, so its signal cannot miss the empty check.
  final done = f.block(),
      notify = f.block(),
      signal = f.block(),
      unlock = f.block();
  write.end = Branch(locked, notify.edge(), done.edge());
  done.end = Return(done.number(0));
  notify.end = Branch(last, unlock.edge(), signal.edge());
  signal
    ..call(_signal, [signal.offset(inbox, _ready)])
    ..end = Jump(unlock.edge());
  unlock.end = Return(unlock.call(_mutexUnlock, [inbox]));
  return f.finish();
}

List<LirFunction> callbackServices(bool Function(Declaration) used) {
  final captures = used(callbackContext), listeners = used(postCallback);
  return [
    for (final op in [
      openCallback,
      closeCallback,
      closeListener,
      callbackKeepsAlive,
      keepCallbackAlive,
    ])
      if (used(op)) _registration(op, captures: captures, listeners: listeners),
    if (captures) _environment(),
    if (listeners) postMessage(),
  ];
}

WordBlock startCallbacks(
  WordBuilder f,
  WordBlock b, {
  required bool systemV,
  required bool local,
  required bool listeners,
}) {
  if (local) {
    b.write(
      b.add(DataAddress(callbackState)),
      _thread,
      b.add(threadIdentity(systemV: systemV)),
    );
  }
  // On glibc both PTHREAD_MUTEX_INITIALIZER and PTHREAD_COND_INITIALIZER
  // are zero. The process owns the inbox for its entire lifetime.
  if (!listeners || systemV) return b;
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

WordBlock receiveCallbacks(
  WordBuilder f,
  WordBlock b, {
  required bool listeners,
  required bool captures,
  required Declaration? single,
}) {
  final data = b.add(DataAddress(callbackState));
  final poll = f.block(), wait = f.block(), done = f.block();
  if (!listeners) {
    b.end = Jump(poll.edge());
    poll.end = Branch(poll.read(data, _active), wait.edge(), done.edge());
    wait
      ..call(_pause, [])
      ..end = Jump(poll.edge());
    return done;
  }
  final inbox = b.add(DataAddress(callbackInbox));
  final gate = b.offset(inbox, _gate);
  final lock = f.block(), empty = f.block(), detach = f.block();
  final zero = b.number(0);
  b.end = Jump(lock.edge());
  lock
    ..lock(inbox)
    ..end = Jump(poll.edge());
  _claimInbox(f, poll, gate, detach.edge());
  final head = detach.read(inbox, _front);
  // Return a complete block chain to its sole reader. No allocation,
  // wait for a message or Dart call keeps the publishing gate held here.
  final batch = f.block(1);
  detach
    ..write(inbox, _front, zero)
    ..write(inbox, _back, zero)
    ..add(ReleaseWord(gate))
    ..end = Branch(head, batch.edge([head]), empty.edge());
  empty.end = Branch(empty.read(data, _active), wait.edge(), done.edge());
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
    _deliver(f, take, block, captures, finish);
  }
  finish
    ..call(nativeFree, [block])
    ..end = Branch(next, take.edge([next]), lock.edge());
  return done;
}

void _deliver(
  WordBuilder f,
  WordBlock take,
  ValueId block,
  bool captures,
  WordBlock finish,
) {
  final item = f.block(1);
  final end = take.read(block, 8);
  take.end = Jump(item.edge([take.offset(block, _messages)]));
  final cursor = item.parameters.single;
  final argument = item.read(cursor, 0);
  final action = item.read(cursor, 8);
  var run = item, advance = item;
  if (captures) {
    run = f.block();
    advance = f.block();
    final release = f.block();
    item.end = Branch(action, run.edge(), release.edge());
    run.end = Jump(advance.edge());
    release
      ..write(_root(release, argument), 0, release.number(0))
      ..end = Jump(advance.edge());
  }
  run.add(CallAddress(action, [argument], collects: true));
  final next = advance.offset(cursor, 16);
  advance.end = Branch(
    advance.add(UnsignedLessI64(next, end)),
    item.edge([next]),
    finish.edge(),
  );
}

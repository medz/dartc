part of '../dartc_runtime.dart';

const suspendedFrames = 'dartc.suspended';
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

const _pending = 112;
const callbackInboxBytes = _pending + 8;

/// Publish a private node or detach the whole chain. The first aligned
/// load is only a guess. The CAS acquires the actual head, so a sender
/// never follows a pointer which the owner might already have freed.
(WordBlock, ValueId) _exchange(
  WordBuilder f,
  WordBlock start,
  ValueId inbox, [
  ValueId? node,
]) {
  final at = start.offset(inbox, _pending);
  final value = node ?? start.number(0);
  final attempt = f.block(1), done = f.block();
  start.end = Jump(attempt.edge([start.read(at, 0)]));
  final previous = attempt.parameters.single;
  if (node != null) attempt.write(node, 0, previous);
  final seen = attempt.call(compareExchangeWord, [at, previous, value]);
  attempt.end = Branch(
    attempt.add(EqualI64(seen, previous)),
    done.edge(),
    attempt.edge([seen]),
  );
  return (done, previous);
}

/// A sender dedicated to a single destination needs only the payload.
LirFunction postMessage({Declaration? sender}) {
  final single = sender != null;
  final f = WordBuilder(sender ?? postCallback);
  final b = f.block(single ? 1 : 2), add = f.block(), failed = f.block();
  final node = b.call(nativeAllocate, [b.number(single ? 16 : 24)]);
  b.end = Branch(node, add.edge(), failed.edge());
  failed
    ..cold = true
    ..end = Return(failed.call(abortProcess, []));
  add.write(node, 8, b.parameters.first);
  if (!single) add.write(node, 16, b.parameters.last);
  final inbox = add.add(DataAddress(callbackInbox));
  final (sent, previous) = _exchange(f, add, inbox, node);
  final done = f.block(), first = f.block();
  sent.end = Branch(previous, done.edge(), first.edge());
  done.end = Return(done.number(0));
  // Only the first sender can race the owner's transition to waiting.
  first
    ..lock(inbox)
    ..call(_signal, [first.offset(inbox, _ready)])
    ..end = Return(first.call(_mutexUnlock, [inbox]));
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
  if (!listeners) return b;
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

/// Only the owner calls this private listener entry. A detached FIFO is
/// nonempty and every node has the same destination. Consume a node before
/// entering the original body and continue from each normal void return.
LirFunction deliverBatch(LirFunction action) {
  var id = action.valueLimit;
  final head = ValueId(id++), node = ValueId(id++), next = ValueId(id++);
  final arg = ValueId(id++), freed = ValueId(id++), zero = ValueId(id++);
  final entry = BlockId(action.blockLimit);
  final item = BlockId(entry.index + 1), done = BlockId(entry.index + 2);
  final advance = Branch(next, Edge(item, [next]), Edge(done));
  return action.withBlocks([
    BasicBlock(entry, [head], [], Jump(Edge(item, [head]))),
    BasicBlock(
      item,
      [node],
      [
        (next, LoadWord(node, .word)),
        (arg, LoadWord(node, .word, 8)),
        (freed, CallDirect(nativeFree, [node])),
      ],
      Jump(Edge(action.blocks.first.id, [arg])),
    ),
    for (final b in action.blocks)
      if (b.end is Return)
        BasicBlock(b.id, b.parameters, b.definitions, advance, cold: b.cold)
      else
        b,
    if (action.blocks.any((b) => b.end is Return))
      BasicBlock(done, [], [(zero, ConstI64(0))], Return(zero)),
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
  // Detach the complete FIFO. Other senders can fill a new queue during
  // delivery. The owner finishes the detached batch before polling again.
  final lock = f.block(), empty = f.block(), detach = f.block();
  b.end = Jump(lock.edge());
  lock
    ..lock(inbox)
    ..end = Jump(poll.edge());
  final (ready, latest) = _exchange(f, poll, inbox);
  ready.end = Branch(latest, detach.edge(), empty.edge());
  empty.end = Branch(empty.read(data, _active), wait.edge(), done.edge());
  wait
    ..wait(inbox, _ready)
    ..end = Jump(poll.edge());
  // Reverse only detached nodes, restoring publication order. The next
  // sender can already start a new batch.
  final reverse = f.block(2), take = f.block();
  final zero = detach.number(0);
  detach
    ..unlock(inbox)
    ..end = Jump(reverse.edge([latest, zero]));
  final [head, earlier] = reverse.parameters;
  final rest = reverse.read(head, 0);
  reverse
    ..write(head, 0, earlier)
    ..end = Branch(rest, reverse.edge([rest, head]), take.edge());
  // A non-keeping listener can outlive main. Its static synchronization
  // objects remain valid until process exit.
  done.unlock(inbox);
  if (single != null) {
    take
      ..add(CallDirect(single, [head], collects: true))
      ..end = Jump(lock.edge());
    return done;
  }
  final item = f.block(1);
  take.end = Jump(item.edge([head]));
  final node = item.parameters.single;
  final next = item.read(node, 0);
  final argument = item.read(node, 8);
  final action = item.read(node, 16);
  item.call(nativeFree, [node]);
  var run = item, advance = item;
  if (captures) {
    run = f.block();
    advance = f.block();
    final release = f.block();
    item.end = Branch(action, run.edge(), release.edge());
    run.end = Jump(advance.edge());
    release
      ..write(_root(release, argument), 0, zero)
      ..end = Jump(advance.edge());
  }
  run.add(CallAddress(action, [argument], collects: true));
  advance.end = Branch(next, item.edge([next]), lock.edge());
  return done;
}

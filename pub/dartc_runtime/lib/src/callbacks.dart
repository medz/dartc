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
const callbackInbox = 'dartc.inbox';
const currentThread = (library: 'libc', name: 'pthread_self');
const sameThread = (library: 'libc', name: 'pthread_equal');
const _pause = (library: 'libc', name: 'pause');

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
    if (captures) {
      final root = _root(b, index);
      if (listeners) {
        // Keep the environment through every already accepted delivery.
        final inbox = b.add(DataAddress(callbackInbox));
        b.lock(inbox);
        final pending = b.read(b.advance(inbox, index, 8), _inFlight);
        b.write(root, 0, b.add(SelectI64(pending, b.read(root, 0), zero)));
        b.unlock(inbox);
      } else {
        b.write(root, 0, zero);
      }
    }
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

// Writers publish only a code address and one native word. The owner pops
// in FIFO order and releases the mutex before invoking any Dart code.
const _pending = 112, _tail = 120;
const _inFlight = 128;
int callbackInboxBytes(int captures) => _inFlight + 8 * captures;

LirFunction _postMessage(bool captures) {
  final f = WordBuilder(postCallback);
  final b = f.block(3), add = f.block(), failed = f.block();
  final first = f.block(), append = f.block(), done = f.block();
  final [action, argument, index] = b.parameters;
  final node = b.call(nativeAllocate, [b.number(captures ? 32 : 24)]);
  b.end = Branch(node, add.edge(), failed.edge());
  failed
    ..cold = true
    ..end = Return(failed.call(abortProcess, []));
  final inbox = add.add(DataAddress(callbackInbox));
  add
    ..write(node, 0, add.number(0))
    ..write(node, 8, action)
    ..write(node, 16, argument)
    ..lock(inbox);
  if (captures) {
    add.write(node, 24, index);
    final counter = add.advance(inbox, index, 8);
    add.write(
      counter,
      _inFlight,
      add.add(AddI64(add.read(counter, _inFlight), add.number(1))),
    );
  }
  final tail = add.read(inbox, _tail);
  add.end = Branch(tail, append.edge(), first.edge());
  first
    ..write(inbox, _pending, node)
    ..end = Jump(done.edge());
  append
    ..write(tail, 0, node)
    ..end = Jump(done.edge());
  done
    ..write(inbox, _tail, node)
    ..call(_signal, [done.offset(inbox, _ready)])
    ..unlock(inbox)
    ..end = Return(done.number(0));
  return f.finish();
}

List<LirFunction> callbackServices(bool Function(Declaration) used) {
  final captures = used(callbackContext), listeners = used(postCallback);
  return [
    for (final op in [
      openCallback,
      closeCallback,
      callbackKeepsAlive,
      keepCallbackAlive,
    ])
      if (used(op)) _registration(op, captures: captures, listeners: listeners),
    if (captures) _environment(),
    if (listeners) _postMessage(captures),
  ];
}

WordBlock startCallbacks(
  WordBuilder f,
  WordBlock b, {
  required bool local,
  required bool listeners,
}) {
  if (local) {
    b.write(
      b.add(DataAddress(callbackState)),
      _thread,
      b.call(currentThread, []),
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

WordBlock receiveCallbacks(
  WordBuilder f,
  WordBlock b, {
  required bool listeners,
  required bool captures,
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
  final empty = f.block(), take = f.block(), last = f.block(), run = f.block();
  b
    ..lock(inbox)
    ..end = Jump(poll.edge());
  final node = poll.read(inbox, _pending);
  poll.end = Branch(node, take.edge(), empty.edge());
  empty.end = Branch(empty.read(data, _active), wait.edge(), done.edge());
  wait
    ..wait(inbox, _ready)
    ..end = Jump(poll.edge());
  final next = take.read(node, 0);
  take
    ..write(inbox, _pending, next)
    ..end = Branch(next, run.edge(), last.edge());
  last
    ..write(inbox, _tail, next)
    ..end = Jump(run.edge());
  run.unlock(inbox);
  final action = run.read(node, 8), argument = run.read(node, 16);
  final index = captures ? run.read(node, 24) : null;
  run
    ..call(nativeFree, [node])
    ..add(CallAddress(action, [argument], collects: true))
    ..lock(inbox);
  if (index != null) {
    final counter = run.advance(inbox, index, 8);
    final left = run.add(SubI64(run.read(counter, _inFlight), run.number(1)));
    run.write(counter, _inFlight, left);
    final open = run.read(run.advance(data, index, 8), _flags);
    final root = _root(run, index);
    run.write(
      root,
      0,
      run.add(
        SelectI64(run.add(OrI64(left, open)), run.read(root, 0), run.number(0)),
      ),
    );
  }
  run.end = Jump(poll.edge());
  // A non-keeping listener can outlive main. Its static synchronization
  // objects remain valid until process exit.
  done.unlock(inbox);
  return done;
}

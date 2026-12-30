part of '../dartc_runtime.dart';

const joinLibraryIsolates = Declaration(
  library: 'dartc:runtime',
  name: 'joinChildren',
);
const disposeLibraryIsolates = Declaration(
  library: 'dartc:runtime',
  name: 'disposeIsolates',
);

// The parent owns the list. A child only writes the last word, before it
// releases its block for reuse. Only joining proves it has left the image.
const _nextChild = 8, _finished = 16;
const _destroyAttributes = Declaration(
  library: 'libc',
  name: 'pthread_attr_destroy',
);

extension on _IsolateThreads {
  /// The system owns the stacks of library threads, also on Darwin. The
  /// stack slot holds the children and the unused overflow slot their node.
  void _startChild(
    WordBuilder f,
    WordBlock open,
    ValueId block,
    WordBlock release,
    WordBlock done,
  ) {
    final create = f.block(), add = f.block(), fail = f.block();
    final parent = open.data(isolateState);
    final node = open.call(nativeAllocate, [open.number(24)]);
    open.branch(node, create, release);
    final zero = create.number(0);
    create
      ..write(node, _finished, zero)
      ..write(block, _abandon, node);
    if (layout.host == .windows) {
      final thread = create.call(windowsCreateThread, [
        zero,
        create.number(_isolateStackBytes),
        create.data(symbol(_isolateMain)),
        block,
        create.number(0x10000),
        zero,
      ]);
      create.write(node, 0, thread);
      create.branch(thread, add, fail);
    } else {
      final attributes = create.add(StackSpace(64));
      create
        ..call(_attributes, [attributes])
        ..call(_setStackBytes, [attributes, create.number(_isolateStackBytes)]);
      final status = _createThreadOf(create, node, attributes, block);
      create.call(_destroyAttributes, [attributes]);
      create.branch(status, fail, add);
    }
    fail
      ..call(nativeFree, [node])
      ..end = Jump(release.edge());
    // Reap the previous batch without waiting for an active sibling.
    final look = f.block(), check = f.block(), reap = f.block();
    add
      ..write(node, _nextChild, add.read(parent, _stack))
      ..write(parent, _stack, node)
      ..end = Jump(look.edge());
    final head = look.read(node, _nextChild);
    look.branch(head, check, done);
    check.branch(
      check.add(AcquireWord(check.offset(head, _finished))),
      reap,
      done,
    );
    reap.write(node, _nextChild, reap.read(head, _nextChild));
    _joinChild(f, reap, head, look);
  }

  void _joinChild(WordBuilder f, WordBlock b, ValueId node, WordBlock next) {
    final fail = f.block(), free = f.block();
    b.branch(b.status(joinThread, [b.read(node, 0), b.number(0)]), fail, free);
    fail.end = Return(fail.call(abortProcess, []));
    free
      ..call(nativeFree, [node])
      ..end = Jump(next.edge());
  }

  LirFunction _joinChildren() {
    final f = WordBuilder(joinLibraryIsolates), b = f.block();
    final check = f.block(), join = f.block(), done = f.block();
    final parent = b.data(isolateState);
    b.jump(check);
    final node = check.read(parent, _stack);
    check.branch(node, join, done);
    join.write(parent, _stack, join.read(node, _nextChild));
    _joinChild(f, join, node, check);
    done.end = Return(done.number(0));
    return f.finish();
  }

  LirFunction _disposeLibrary() {
    final f = WordBuilder(disposeLibraryIsolates), b = f.block();
    final clean = f.block(), end = f.block();
    final root = b.data(isolateState);
    final mapping = b.read(root, _mapping);
    b.call(disposeHeap, []);
    final shared = b.data(symbol(sharedWord));
    final spare = b.read(shared, _spareBlock);
    b.branch(spare, clean, end);
    final memory = clean.read(spare, _mapping);
    clean
      ..add(SwapIsolate(spare))
      ..call(dropHeap, [])
      ..add(SwapIsolate(root))
      ..call(unmapPages, [memory, clean.number(2 * layout.bytes)])
      ..end = Jump(end.edge());
    end.end = Return(
      end.call(unmapPages, [mapping, end.number(2 * layout.bytes)]),
    );
    return f.finish();
  }
}

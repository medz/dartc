part of '../dartc_runtime.dart';

const startWorker = (library: 'dartc:runtime', name: 'startWorker');
const finishWorker = (library: 'dartc:runtime', name: 'finishWorker');

const _create = (library: 'libc', name: 'pthread_create');
const _join = (library: 'libc', name: 'pthread_join');
const _abortProcess = (library: 'libc', name: 'abort');

const threadImports = {_create: 4, _join: 2, _abortProcess: 0};

/// The record belongs to the caller. Only pthread_create writes its first
/// word. The worker consumes its arguments before replacing them with a result.
LirFunction workerEntry(Declaration entry, MirFunction target) {
  final builder = WordBuilder(entry);
  final block = builder.block(1);
  final record = block.parameters.single;
  final result = block.add(
    CallDirect(target.declaration, [
      for (var i = 0; i < target.parameters.length; i++)
        block.add(LoadWord(record, .word, 8 * (i + 1))),
    ], signature: target.signature),
  );
  block.add(StoreWord(record, result, .word, 8));
  block.end = Return(block.number(0));
  return builder.finish();
}

/// Zero means the worker needs joining. A short pair and a failed create
/// both run the first call here, before the caller executes the second.
LirFunction launchWorker() {
  final builder = WordBuilder(startWorker);
  final begin = builder.block(3), launch = builder.block();
  final serial = builder.block(), started = builder.block();
  final [record, entry, short] = begin.parameters;
  final zero = begin.number(0);
  begin.end = Branch(short, serial.edge(), launch.edge());
  final status = launch.add(CallDirect(_create, [record, zero, entry, record]));
  launch.end = Branch(
    launch.add(ZeroExtendI32(status)),
    serial.edge(),
    started.edge(),
  );
  started.end = Return(zero);
  serial.add(CallAddress(entry, [record]));
  serial.end = Return(serial.number(1));
  return builder.finish();
}

/// The worker has no other joiner. Never read or release the record until
/// the join has established that the thread has returned.
LirFunction awaitWorker() {
  final builder = WordBuilder(finishWorker);
  final begin = builder.block(2), join = builder.block();
  final done = builder.block(), failed = builder.block();
  final [record, serial] = begin.parameters;
  begin.end = Branch(serial, done.edge(), join.edge());
  final thread = join.add(LoadWord(record, .word));
  final status = join.add(CallDirect(_join, [thread, join.number(0)]));
  join.end = Branch(
    join.add(ZeroExtendI32(status)),
    failed.edge(),
    done.edge(),
  );
  failed.end = Return(failed.add(CallDirect(_abortProcess, [])));
  done.end = Return(done.add(LoadWord(record, .word, 8)));
  return builder.finish();
}

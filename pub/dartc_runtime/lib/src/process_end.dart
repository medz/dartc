part of '../dartc_runtime.dart';

/// Has a library know the end of its process from that of its image. It is
/// called once, and nobody needs to on Windows, which tells them apart.
const watchProcess = Declaration(
  library: 'dartc:runtime',
  name: 'watchProcess',
);

/// The address of a word that is not zero once the process ends.
const processEnds = 'dartc.processEnds';

/// Whether the image of a library goes, and not the process ends or nobody
/// called [watchProcess] where it is needed. It takes the last value that Windows
/// gives to what ends a library which a loader maps alone.
const isUnloaded = Declaration(library: 'dartc:runtime', name: 'isUnloaded');

/// Whether Windows ends the process.
const isEnding = Declaration(library: 'dartc:runtime', name: 'isEnding');

/// What the end of the process calls with a word, in which it leaves a number
/// that is not zero. It is a function of C, which outlasts the library.
const processEndHandler = 'time';

/// The body of [watchProcess] for a library that a loader maps alone if it
/// [isShared]. Without the handle of an image, the handler only runs at the end
/// of the process.
LirFunction watchProcessEnd({required bool isDarwin, required bool isShared}) {
  final f = WordBuilder(watchProcess), entry = f.block(), fail = f.block();
  fail.end = Return(fail.call(abortProcess, []));
  var b = f.block();
  final word = entry.call(nativeAllocate, [entry.number(8)]);
  entry.branch(word, b, fail);
  b.write(word, 0, b.number(0));
  final ValueId handler;
  if (isShared) {
    final name = b.add(StackSpace(8)), found = f.block();
    b.write(name, 0, b.number(0x656d6974)); // "time"
    final any = b.number(isDarwin ? -2 : 0);
    handler = b.call(findSymbol, [any, name]);
    b.branch(handler, found, fail);
    b = found;
  } else {
    handler = b.data(processEndHandler);
  }
  final done = f.block(), zero = b.number(0);
  b.branch(b.status(onProcessExit, [handler, word, zero]), fail, done);
  done
    ..write(done.data(processEnds), 0, word)
    ..end = Return(done.number(0));
  return f.finish();
}

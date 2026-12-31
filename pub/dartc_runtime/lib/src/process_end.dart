part of '../dartc_runtime.dart';

/// Has a library know the end of its process from that of its image. It is
/// called once, and nobody needs to on Windows, which tells them apart.
const watchProcess = Declaration(
  library: 'dartc:runtime',
  name: 'watchProcess',
);

/// The address of a word that is not zero once the process ends.
const processEnds = 'dartc.processEnds';

/// What the end of the process calls with a word, in which it leaves a number
/// that is not zero. It is a function of C, which outlasts the library.
const processEndHandler = 'time';

final _imageWith = windowsFunction('GetModuleHandleExW');
final _moduleOf = windowsFunction('GetModuleHandleW');
final _functionOf = windowsFunction('GetProcAddress');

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

/// How many values the loader gives to what ends a library.
int endParameters({required bool isWindows, required bool isShared}) =>
    isWindows && isShared ? 3 : 0;

/// Goes on in the block that this gives if the image goes, and in [done] if the
/// process ends, or if nobody called [watchProcess] where it is needed. The
/// parameters of [b] are those that [endParameters] tells of. The library has
/// something at [own].
WordBlock ifUnloaded(
  WordBuilder f,
  WordBlock b,
  WordBlock done, {
  required bool isWindows,
  required bool isShared,
  required String own,
}) {
  final next = f.block();
  if (isWindows && isShared) {
    // The last argument of DllMain tells why the image goes.
    b.branch(b.parameters.last, done, next);
    return next;
  }
  final other = f.block();
  if (!isWindows) {
    final word = b.read(b.data(processEnds), 0);
    b.branch(word, other, done);
    other.branch(other.read(word, 0), done, next);
    return next;
  }
  // An executable stays, so that this is the end of the process.
  final image = b.add(StackSpace(8)), first = b.add(StackSpace(8));
  // Neither adds a reference.
  b
    ..call(_imageWith, [b.number(6), b.data(own), image])
    ..call(_imageWith, [b.number(2), b.number(0), first]);
  final isFirst = b.equal(b.read(image, 0), b.read(first, 0));
  b.branch(isFirst, done, other);
  other.branch(_isEnding(other), done, next);
  return next;
}

/// Whether Windows ends the process. All other threads are gone then. This
/// finds the function by its name, so that a host need not link ntdll.
ValueId _isEnding(WordBlock b) {
  ValueId text(List<int> words) {
    final at = b.add(StackSpace(8 * words.length));
    for (final (i, word) in words.indexed) {
      b.write(at, 8 * i, b.number(word));
    }
    return at;
  }

  // "ntdll" in UTF-16, and RtlDllShutdownInProgress.
  final library = b.call(_moduleOf, [
    text([0x6c00640074006e, 0x6c]),
  ]);
  final function = b.call(_functionOf, [
    library,
    text([0x68536c6c446c7452, 0x6e496e776f647475, 0x73736572676f7250, 0]),
  ]);
  final ends = b.add(CallAddress(function, [], abi: const CallSignature()));
  return b.add(AndI64(ends, b.number(0xff))); // One byte.
}

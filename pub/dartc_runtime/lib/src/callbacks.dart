part of '../dartc_runtime.dart';

// The link is zero or a word-aligned frame until the image releases its heap.
const releasedFrames = -1;
const suspendNative = Declaration(
  library: 'dartc:runtime',
  name: 'suspendNative',
);
const resumeNative = Declaration(
  library: 'dartc:runtime',
  name: 'resumeNative',
);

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

/// The one thread on which C may call back.
const callbackOwner = 'dartc.callbackOwner';
const currentThread = Declaration(library: 'libc', name: 'pthread_self');
const sameThread = Declaration(library: 'libc', name: 'pthread_equal');

/// A System V process can use its thread pointer only after its host
/// initialized TLS. A kernel entry has neither a loader nor a TCB.
enum CallbackThread() {
  darwin,
  linuxHost,
  linuxKernel,
  windows;

  /// Whether equal identities are equal words.
  bool get isWord => this != darwin;

  WordOp get identity => switch (this) {
    darwin => CallDirect(currentThread, []),
    linuxHost || windows => ThreadPointer(),
    linuxKernel => CallDirect(systemThreadId, []),
  };
}

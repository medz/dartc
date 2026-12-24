part of '../dartc_runtime.dart';

// The link is zero or a word-aligned frame until the image releases its heap.
const releasedFrames = -1;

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

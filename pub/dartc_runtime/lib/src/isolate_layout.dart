part of '../dartc_runtime.dart';

/// Where each symbol is in the block of an isolate, which has [bindings] bytes
/// of variables. The block starts at a multiple of [bytes], so an address in its
/// signal stack leads to it.
final class IsolateLayout(
  final int bindings, {

  /// Whether some variable does not start with zeros.
  required final bool hasTemplate,

  /// Who starts its threads.
  required final CallbackThread host,

  /// Where each thread of an executable of Linux has a word of its own, from
  /// its thread pointer on, if the program needs one.
  final int? threadWord,

  /// Whether the threads of a host have it. No stack is watched there.
  final bool isLibrary = false,
}) {
  late final int _heapStart = isLibrary ? 96 : 64;
  late final Map<String, int> offsets = {
    isolateState: 0,
    caughtObject: 48,
    suspendedFrames: 56,
    heapState: _heapStart,
    callbackOwner: _heapStart + _held + 8,
    bindingData: _heapStart + _held + 16,
    if (!isLibrary) signalStack: _signalStart,
  };
  late final int _signalStart = (_heapStart + _held + 16 + bindings + 15) & -16;
  late final int bytes =
      1 << (_signalStart + (isLibrary ? 0 : signalStackBytes) - 1).bitLength;
}

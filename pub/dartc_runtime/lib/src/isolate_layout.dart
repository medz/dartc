part of '../dartc_runtime.dart';

/// Where each symbol is in the block of an isolate, which has [bindings] bytes
/// of variables. The block starts at a multiple of [bytes], so an address in its
/// signal stack leads to it.
final class IsolateLayout(
  final int bindings, {

  /// Who starts its threads.
  required final CallbackThread host,

  /// Whether the threads of a host have it. No stack is watched there.
  final bool isLibrary = false,
}) {
  /// Where the state of the heap is in every program, for functions that are
  /// compiled before it. The word in front of it is for libraries.
  static const heapPlace = isolateHeap;

  /// Where that has the memory of an isolate for its heap.
  static const heldPlace = _held;

  late final Map<String, int> offsets = {
    isolateState: 0,
    caughtObject: isolateCaught,
    suspendedFrames: isolateSuspended,
    heapState: heapPlace,
    callbackOwner: heapPlace + _held + 8,
    bindingData: _bindingStart,
    if (!isLibrary) signalStack: _signalStart,
  };
  late final int _bindingStart = isLibrary ? _hostPlace + 8 : _nextHost;
  late final int _signalStart = (_bindingStart + bindings + 15) & -16;
  late final int bytes =
      1 << (_signalStart + (isLibrary ? 0 : signalStackBytes) - 1).bitLength;

  /// The numbers before what the [count] bytes of variables start with.
  Int64List template(int count) => Int64List(templateStart ~/ 8)
    ..[templateMapping ~/ 8] = 2 * bytes
    ..[templateLast ~/ 8] = bytes - 1
    ..[templateCleared ~/ 8] = _signalStart - isolateStackBase
    ..[templatePlace ~/ 8] = _bindingStart
    ..[templateCount ~/ 8] = count;
}

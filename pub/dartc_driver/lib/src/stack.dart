part of '../dartc_driver.dart';

// The target's allowance for a chain of unchecked integer frames.
const _uncheckedStackBytes = 4096;

typedef _Frame = ({int own, int service});

/// Use the same lowered calls as the frame calculation. Lowering can
/// reserve a group of objects on behalf of a callee or omit a barrier.
_Frame _nativeFrame(MirFunction body, HeapCalls calls) {
  final code = body.lower(
    heapCalls: calls,
    literal: (_) => '',
    symbol: (_) => '',
    bindings: {for (final word in body.bindingWords) word: 0},
  );
  return (
    own: wordServiceFrameBound(code),
    service: calleeFrameBound(
      code,
      indirectBytes: 0,
      direct: (id) => switch (id) {
        allocateObject || allocateBytes || rememberStore => _heapFrames[id]!,
        copyString => _commandServiceFrames[id]!,
        _ => 0,
      },
    ),
  );
}

final class _IntegerFrames(final Map<Declaration, MirFunction> bodies) {
  final _frames = <Declaration, _Frame>{};
  late final _inliner = LeafInliner(bodies);
  late final _calls = _heapCalls(bodies);

  int of(Declaration id) {
    final frame = at(id);
    return frame.own + frame.service;
  }

  _Frame at(Declaration id) => _frames.putIfAbsent(id, () {
    final body = bodies[id]!;
    final plain = _nativeFrame(body, _calls);
    final optimized = _nativeFrame(
      _inliner.inline(body, maxValues: _maxMirValues).optimize(),
      _calls,
    );
    return (
      own: max(plain.own, optimized.own),
      service: max(plain.service, optimized.service),
    );
  });
}

// Reporting completes before shutdown begins. Both take place while the
// failing command or console writer is still on the stack.
final _failureFrames = max(
  wordServiceFrameBound(diagnosticWriter()),
  _heapFrames[terminateCommand]!,
);

final _commandServiceFrames = <Declaration, int>{
  // The linker entries call the host directly. As for indirect C calls,
  // the argument area belongs to the caller and there is no generated
  // Dart callee frame. This says nothing about termination or effects.
  openLibrary: 0,
  findSymbol: 0,
  closeLibrary: 0,
  // The front end confines each lookupFunction result to its declaring
  // function. Charge that function for its private native calls.
  nativeAllocate: _heapFrames[nativeAllocate]!,
  nativeFree: _heapFrames[nativeFree]!,
  parseArgument: wordServiceFrameBound(parseCommandInteger()),
  commandError:
      wordServiceFrameBound(failCommand(resources: false, linux: true)) +
      _failureFrames,
  readProperty: wordServiceFrameBound(propertyAccess(write: false)),
  updateProperty:
      wordServiceFrameBound(propertyAccess(write: true)) +
      _heapFrames[allocateObject]!,
  detachEvents: wordServiceFrameBound(eventRemoval()),
  consoleLine: consoleFrameBound() + _failureFrames,
  decimalText: integerFrameBound(formatDecimal()),
  stringEquals: wordServiceFrameBound(stringEqualsService()),
  copyString: wordServiceFrameBound(copyStringService(_anyTags)),
  integerString:
      wordServiceFrameBound(integerStringService(_anyTags)) +
      _heapFrames[allocateBytes]!,
  floatingString:
      wordServiceFrameBound(floatingStringService(_anyTags)) +
      max(
        wordServiceFrameBound(floatingDigitsService()),
        _heapFrames[allocateBytes]!,
      ),
  stringUtf8:
      wordServiceFrameBound(stringUtf8Service(_anyTags)) +
      _heapFrames[allocateBytes]!,
};

// Frame sizes do not depend on tag values.
const GeneralTags _anyTags = (
  none: 0,
  integer: 1,
  boolean: 2,
  floating: 3,
  narrow: 4,
  wide: 5,
);

final _heapFrames = _heapFrameBounds();

/// Include each optional root source, trace step and release on the
/// longest call path. Varying offsets and layout counts are data.
Map<Declaration, int> _heapFrameBounds() {
  final heap =
      HeapPlan(
        [
          // Include distinct widths and the multiword occupancy loop.
          HeapLayout(5, [0]),
          HeapLayout(3, [2], weak: WeakFields.property(0, 1)),
          HeapLayout(5, [0, 1], weak: WeakFields.event(2, 3, 4)),
          HeapLayout(0, [], stride: 8),
          HeapLayout(0, [], stride: 1),
          HeapLayout(6, [], weak: resourceFields),
        ],
        everyAllocation: false,
        roots: const HeapRoots(globals: '', count: 1, suspended: ''),
      ).services(
        _pages(linux: false),
        anchor: '',
        entries: {
          rememberStore,
          nextAttachment,
          registerResource,
          settleResources,
          closeResourcesAtExit,
          allocateBytes,
        },
      );
  final (:release, :services) = linuxCommandFrames();
  return callFrameBounds(
    [...heap, release, ...services],
    indirectBytes: wordServiceFrameBound(release),
    frameBytes: wordServiceFrameBound,
  );
}

part of 'formal.dart';

void _arrayRequests(List<String> lines) {
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    for (final (target, stride) in [
      (allocateBytes, 1),
      (allocateReferences, 8),
    ]) {
      for (final (roots, external, stress, other) in [
        (<int>[], false, false, false),
        ([40], false, false, false),
        (<int>[], true, false, false),
        (<int>[], false, true, false),
        (<int>[], false, false, true),
      ]) {
        final frames = FrameUses()..include(roots, [], {});
        final fn =
            HeapPlan(
                  [HeapLayout(0, [], stride: stride)],
                  everyAllocation: stress,
                  frames: frames,
                )
                .services(
                  (
                    map: _HeapTrace._map,
                    abort: _HeapTrace._abort,
                    anonymous: linux ? 32 : 4096,
                  ),
                  anchor: 'anchor',
                  ownsCursor: !external,
                  instructionBytes: unit,
                  entries: {target, if (other) allocateObject},
                )
                .singleWhere((f) => f.declaration == target);
        final calls = fn.blocks
            .expand((b) => b.definitions)
            .map((d) => d.$2)
            .whereType<CallDirect>();
        final own = !calls.any((c) => c.target == allocateObject);
        lines.add(
          'example : sole_array.choice $roots $external $stress $other $own = true := by decide +kernel',
        );
        if (own) _arrayTrace(lines, fn, unit, linux, stride);
      }
    }
  }
}

// Use unmodified generated LIR and observe the exact order of all
// effects. Treat memset by its public ABI even at the final legal length.
void _arrayTrace(
  List<String> lines,
  LirFunction fn,
  int unit,
  bool linux,
  int stride,
) {
  final state = _HeapTrace._symbols[heapState]!;
  const base = _HeapTrace.arena;
  final m = _HeapTrace(unit, linux, open: false);
  m.code[fn.declaration] = fn;
  final events = <String Function()>[];
  m.observeBytes = (_, at, width) => events.add(() => '.read $at $width');
  m.observeWrite = (at, width) =>
      events.add(() => '.write $at $width ${m.load(at, width)}');
  var failMap = true;
  m.system = (name, args) {
    switch (name) {
      case 'mmap':
        events.add(() => '.map $args');
        return failMap ? -1 : base;
      case 'abort':
        events.add(() => '.abort');
        throw _HeapTrace._abort;
      case 'memset':
        events.add(() => '.clear $args');
        return args.first;
      default:
        throw StateError(name);
    }
  };
  final limit = (heapFormat.reservationBytes - heapFormat.payload) ~/ stride;
  var fresh = true, tag = 12;
  for (final n in [9, 9, 0, limit, 1, limit + 1]) {
    int? result;
    events.clear();
    try {
      result = m.call(fn.declaration, [tag, n]);
    } catch (e) {
      if (e != _HeapTrace._abort) rethrow;
    }
    final ops = events.map((e) => e()).toList();
    final trace = '($ops,${result == null ? 'none' : 'some $result'})';
    if (failMap || n > limit) {
      lines.add(
        'example : sole_array.failure $linux $state $stride $n $trace = true := by decide +kernel',
      );
      failMap = false;
    } else {
      final claim =
          'sole_array.success $linux $fresh $state $base $stride $tag $n';
      lines.add('example : $claim $trace = true := by decide +kernel');
      if (n == 1) {
        final omitted = [...ops]..removeWhere((op) => op.startsWith('.clear'));
        lines.add(
          'example : $claim ($omitted,some $base) = false := by decide +kernel',
        );
      }
      fresh = false;
    }
    tag++;
  }
}

part of 'formal.dart';

/// The first frame establishes saved addresses. The second uses them
/// before replacing some for the third. Locations are inputs, never read
/// from the pool. The native frame checks supply the machine-code cases.
int _descriptorChecks(List<String> lines) {
  var count = 0;
  for (final (unit, linux) in [(1, true), (4, true), (4, false)]) {
    final n = unit == 4 ? 9 : 4;
    Map<int, int> saves(int k) => {
      for (var i = k - 1; i >= 0; i--) i: (k - i) * 8,
    };
    for (final plans in [
      [
        Safepoint(4, [], saved: saves(n)),
        Safepoint(
          32,
          [72, 88, 128, 504, 512, 552, 1024],
          registers: [0, 2, n - 1],
          saved: saves(3),
        ),
        Safepoint(64, [16], registers: [for (var i = 0; i < n; i++) i]),
      ],
      [
        Safepoint(4, [], saved: {0: 8, 1: 16, 2: 128, 3: 32}),
        Safepoint(32, [], registers: [0, 2], saved: {0: 48, 1: 24}),
        Safepoint(64, [], registers: [0, 1, 2, 3]),
      ],
      [
        Safepoint(4, [], saved: {0: 8, 1: 136, 2: 512, 3: 1024}),
        Safepoint(32, [8, 24], registers: [2, 3], saved: {0: 56, 2: 768}),
        Safepoint(64, [1024], registers: [0, 1, 2, 3]),
      ],
    ]) {
      for (final uses in [null, FrameUses()]) {
        for (final p in plans) {
          uses?.include(p.slots, p.registers, p.saved);
        }
        final table = FrameTable(unit, uses: uses);
        for (final p in plans) {
          table.add(p.offset, p.slots, p.registers, p.saved);
        }
        final expected = [
          for (final (i, p) in plans.indexed)
            '(${(i + 1) * 4096}, [${[for (final d in p.slots) '.slot $d', for (final r in p.registers) '.root $r', for (final e in p.saved.entries) '.save ${e.key} ${e.value}'].join(', ')}])',
        ];
        count += _descriptorTrace(
          lines,
          unit,
          linux,
          uses,
          plans,
          expected,
          table.finish(),
        );
      }
    }
  }
  return count;
}

int _descriptorTrace(
  List<String> lines,
  int unit,
  bool linux,
  FrameUses? uses,
  List<Safepoint> plans,
  List<String> expected,
  Uint8List bytes,
) {
  const frame = _HeapTrace.frame;
  final m = _HeapTrace(unit, linux, frames: uses);
  m.data(heapSafepoints, bytes);
  final start = _HeapTrace._symbols[heapSafepoints]!;
  final offsets = [
    for (final p in plans) m.call(lookupFrame, [p.offset]) - start,
    bytes.length,
  ];
  List<List<int>> decode(Uint8List image) => [
    for (var i = 0; i < plans.length; i++)
      image.sublist(offsets[i], offsets[i + 1]),
  ];
  final raw = decode(bytes);
  List<int> run(Uint8List image) {
    final trace = _HeapTrace(unit, linux, frames: uses);
    final address = trace.allocate(2);
    trace.objects[address] = 0;
    trace.data(heapSafepoints, image);
    for (final (i, p) in plans.indexed) {
      final at = frame + i * 4096;
      trace.store(at, at + 4096);
      trace.store(at + 8, _HeapTrace.text + p.offset);
      for (final d in [...p.slots, ...p.saved.values]) {
        trace.store(at + 4096 - d, address);
      }
    }
    trace.store(frame + 12288 + 8, _HeapTrace.text + 0x4000);
    trace.call(collectGarbage, []);
    return trace.readAt;
  }

  const check = 'frame_code.accepts';
  final reads = run(bytes);
  lines.add(
    'example : $check $expected $raw $reads = true := by decide +kernel',
  );
  // Keep the original oracle. Check wrong bytes with correct reads,
  // then correct bytes with reads made by running the corrupt image.
  void corrupt(int offset, int mask) {
    final bad = Uint8List.fromList(bytes);
    bad[offset] ^= mask;
    final shifted = run(bad);
    lines.add(
      'example : $check $expected $raw $shifted = false := by decide +kernel',
    );
    lines.add(
      'example : $check $expected ${decode(bad)} $reads = false := by decide +kernel',
    );
  }

  switch (plans[1].slots.length) {
    case 0:
      corrupt(offsets[0], 4); // Move a compact save by one word.
    case 2:
      corrupt(offsets[0] + 5, 1); // Move a 512-byte save by one word.
    default:
      corrupt(offsets[1] + 1, 6); // Swap two stack bits.
      corrupt(offsets[2] - 1, 3); // Swap two register bits.
      corrupt(offsets[0], 2); // Change the length of the save bank.
      final cut = [...raw]..last = raw.last.sublist(0, raw.last.length - 1);
      lines.add(
        'example : $check $expected $cut $reads = false := by decide +kernel',
      );
  }
  return 1;
}

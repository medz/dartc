part of 'formal.dart';

/// Bind both allocation calls to their physical argument registers.
/// Each return PC must find the root selected at that call site.
int _allocationSites(List<String> lines) {
  final start = lines.length;
  for (final target in Target.values) {
    _allocationImage(lines, target);
  }
  return lines.length - start;
}

void _allocationImage(List<String> lines, Target target) {
  final arm = target.architecture == .arm64;
  final Assembler a = arm ? Arm64Assembler() : X64Assembler();
  final frame = a.managedFrame({}, (slot) => 40 - 8 * slot);
  final inputs = [
    for (final array in [true, false])
      for (final n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15]) (array, n),
  ];
  final fields = <int>{};
  final starts = <int>[];
  final far = CodeLabel();
  a.jump(far);
  for (final (i, (array, n)) in inputs.indexed) {
    starts.add(a.offset);
    final tag = array ? 3 : n + 4;
    if (!array) fields.add(n);
    final width = array ? heapFormat.payload : heapFormat.allocationSize(n);
    final entry = array ? HeapEntry.reserveReferences : HeapEntry.reserve;
    if (entry.result != .reference || entry.words != 2) {
      throw StateError('Wrong allocation signature');
    }
    a.constant(arm ? 0 : 7, tag);
    a.constant(arm ? 1 : 6, array ? n : width);
    a.call(entry.symbol);
    frame.safepoint(a.offset, [.inSlot(i % 4)]);
  }
  _distantTarget(a, far);
  final built = a.finish({'anchor': 0});
  final (text, maps) = _finishSites(target, built, fields, lines);
  final trace = _HeapTrace(arm ? 4 : 1, target.system == .linux)
    ..data(heapSafepoints, maps);
  _checkSites(lines, inputs, starts, built, text, trace);
}

void _checkSites(
  List<String> lines,
  List<(bool, int)> inputs,
  List<int> starts,
  Assembly built,
  TextSection text,
  _HeapTrace trace,
) {
  final arm = trace.unit == 4;
  // Read the destination after relaxation. The expected width comes
  // from the field count and the ABI, independently of the selector.
  final calls = text.relocations
      .where((r) => r.offset < built.text.bytes.length)
      .toList();
  if (calls.length != inputs.length) throw StateError('Missing allocation');
  for (final (i, (array, n)) in inputs.indexed) {
    final call = calls[i];
    if (call.addend != 0 ||
        !text.symbols.containsKey(call.symbol) ||
        call.kind != (arm ? RelocationKind.call26 : RelocationKind.call32)) {
      throw StateError('Unresolved allocation');
    }
    final dest = switch (call.symbol) {
      'dartc:runtime.allocateReferences' => true,
      'dartc:runtime.initialize' => false,
      _ => throw StateError('Unexpected allocation symbol ${call.symbol}'),
    };
    final pc = call.offset + 4;
    final start = built.finalOffset?.call(starts[i]) ?? starts[i];
    final bytes = Uint8List.sublistView(text.bytes, start, pc);
    final code = arm ? Uint32List.sublistView(bytes) : bytes;
    final at = trace.call(lookupFrame, [pc]);
    final roots = [trace.load(at, 1), trace.load(at + 1, 1)];
    void check(
      bool ok, {
      bool? target,
      int? address,
      List<int>? words,
      List<int>? live,
    }) {
      lines.add(
        'example : allocation.site $arm $array $n ${5 - i % 4} '
        '${target ?? dest} ${address ?? pc - start} ${words ?? code} '
        '${live ?? roots} = $ok := by decide +kernel',
      );
    }

    check(true);
    if (n == 2 || n == 8) {
      check(false, target: !dest);
      check(false, words: [...code]..[arm ? 1 : 5] ^= 1);
      check(false, address: pc - start + (arm ? 4 : 1));
      check(false, words: [...code]..last ^= 1);
      check(false, live: [roots.first + 1, 0]);
    }
  }
}

(TextSection, Uint8List) _finishSites(
  Target target,
  Assembly built,
  Set<int> widths,
  List<String> lines,
) {
  final heap = ManagedHeap({
    3: HeapLayout(0, [], stride: 8),
    for (final n in widths)
      n + 4: HeapLayout(n, [for (var i = 0; i < n; i += 2) i]),
  });
  final object = assembleProgram(
    target,
    (fragments: [], imports: <String>{}),
    prefix: built.text,
    isolated: {heapState: 0},
    anchor: 'anchor',
    heap: heap,
  );
  final data = object.constants;
  // Read the table selected by the final relocations. Derive the strong
  // offsets from the input fields, independently of the descriptor.
  final table = ByteData.sublistView(data[heapLayouts]!);
  final words = [
    for (var i = 0; i < table.lengthInBytes; i += 4)
      table.getUint32(i, .little),
  ];
  void check(int tag, int n, int stride, int bytes) {
    final refs = [for (var i = 0; i < n; i += 2) i];
    final shape = '⟨$tag, $n, $refs, $stride, []⟩';
    final offsets = List.generate(n, heapFormat.offsetOf);
    lines.add(
      'example : accepts $words $shape $bytes $offsets = true := by decide +kernel',
    );
    lines.add('example : extended $words $shape = true := by decide +kernel');
    if (n == 3) {
      final other = [...words]..[words[tag] ~/ 4 + 2] += 8;
      lines.add(
        'example : accepts $other $shape $bytes $offsets = false := by decide +kernel',
      );
    }
  }

  check(3, 0, 8, heapFormat.payload);
  for (final n in widths) {
    check(n + 4, n, 0, heapFormat.allocationSize(n));
  }
  return (object.text, data[heapSafepoints]!);
}

void _distantTarget(Assembler a, CodeLabel far) {
  for (var i = 0; i < 128; i++) {
    a.breakpoint();
  }
  a
    ..bind(far)
    ..ret();
}

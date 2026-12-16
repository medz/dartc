part of 'formal.dart';

/// Exercise each private allocation entry and both sides of the cutoff.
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
  final program = ProgramAssembly(target);
  final frame = program.frame(48, 1, {});
  final arg = arm ? 1 : 6;
  final inputs = [
    for (var n = 0; n <= 6; n++) (true, arg, n, false),
    (true, arg, 2, true),
    (true, 2, 3, false),
    for (final n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15]) (false, arg, n, false),
  ];
  final names = <String>{};
  final fields = <int>{};
  final starts = <int>[];
  final far = CodeLabel();
  a.jump(far);
  for (final (i, (array, reg, n, incoming)) in inputs.indexed) {
    starts.add(a.offset);
    final tag = array ? 3 : n + 4;
    if (!array) fields.add(n);
    final width = array ? heapFormat.payload : heapFormat.allocationSize(n);
    final entry = HeapEntry.allocation(width, references: array ? true : null);
    if (entry.result != .reference) throw StateError('Unrooted allocation');
    names.add(entry.symbol);
    a.constant(arm ? 0 : 7, tag);
    if (entry.words == 2) a.constant(reg, array ? n : width);
    if (incoming) a.bind(CodeLabel());
    program.call(
      a,
      entry.symbol,
      entry.words,
      (s, _) => throw StateError('Expected a heap call to $s'),
    );
    frame.safepoint(a.offset, [.inSlot(i % 4)]);
  }
  _distantTarget(a, far);
  final built = a.finish({'anchor': 0});
  final (text, maps) = _finishSites(
    program,
    built,
    {heapState: 0},
    fields,
    names,
    lines,
  );
  final trace = _HeapTrace(arm ? 4 : 1, target.system == .linux)
    ..data(heapSafepoints, maps);
  _checkSites(lines, inputs, starts, built, text, trace);
}

void _checkSites(
  List<String> lines,
  List<(bool, int, int, bool)> inputs,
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
  for (final (i, (array, reg, n, incoming)) in inputs.indexed) {
    final call = calls[i];
    if (call.addend != 0 ||
        !text.symbols.containsKey(call.symbol) ||
        call.kind != (arm ? RelocationKind.call26 : RelocationKind.call32)) {
      throw StateError('Unresolved allocation');
    }
    final symbol = call.symbol;
    final int dest;
    if (array) {
      dest = symbol == 'dartc:runtime.allocateReferences'
          ? 0
          : _encodedSize(symbol, 'references') + 1;
    } else {
      dest = symbol == 'dartc:runtime.initialize'
          ? 0
          : _encodedSize(symbol, 'allocate');
    }
    final pc = call.offset + 4;
    final start = built.finalOffset?.call(starts[i]) ?? starts[i];
    final bytes = Uint8List.sublistView(text.bytes, start, pc);
    final code = arm ? Uint32List.sublistView(bytes) : bytes;
    final at = trace.call(lookupFrame, [pc]);
    final roots = [trace.load(at, 1), trace.load(at + 1, 1)];
    final site = array ? 'arraySite $arm $incoming $reg' : 'fixedSite $arm';
    void check(
      bool ok, {
      int? target,
      int? address,
      List<int>? words,
      List<int>? live,
    }) {
      lines.add(
        'example : allocation.$site $n ${5 - i % 4} '
        '${target ?? dest} ${address ?? pc - start} ${words ?? code} '
        '${live ?? roots} = $ok := by decide +kernel',
      );
    }

    check(true);
    if (n == 2 || n == 8) {
      check(false, target: dest + 1);
      check(false, address: pc - start + (arm ? 4 : 1));
      check(false, words: [...code]..last ^= 1);
      check(false, live: [roots.first + 1, 0]);
    }
  }
}

int _encodedSize(String symbol, String operation) {
  final prefix = 'dartc:runtime.$operation';
  if (!symbol.startsWith(prefix)) throw StateError('Unexpected entry $symbol');
  return int.parse(symbol.substring(prefix.length));
}

(TextSection, Uint8List) _finishSites(
  ProgramAssembly assembly,
  Assembly built,
  Map<String, int> isolated,
  Set<int> widths,
  Set<String> names,
  List<String> lines,
) {
  final heap = ManagedHeap.forCalls(
    names,
    (heap) {
      heap.describeClass(3, [], references: true, registrations: false);
      for (final n in widths) {
        heap.describeClass(
          n + 4,
          [
            for (var i = 0; i < n; i++)
              (reference: i.isEven, weak: false, integer: i.isOdd),
          ],
          references: null,
          registrations: false,
        );
      }
    },
    globals: 'globals',
    first: 0,
    count: 0,
    suspended: null,
    collectsAlways: false,
    sharedClasses: true,
  );
  final data = <String, Uint8List>{};
  final object = assembly.finish(
    built.text,
    finalOffset: built.finalOffset,
    imports: names,
    constants: data,
    tables: {},
    objects: {},
    isolated: isolated,
    exports: {},
    anchor: 'anchor',
    buildId: null,
    heap: heap,
  );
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

part of 'formal.dart';

/// Check the hot path, both branches and the final call relocation.
/// Each site has a different root, including calls left in place.
int _allocationSites(List<String> lines) {
  final start = lines.length;
  for (final target in Target.values) {
    for (final base in [0, 104, 384]) {
      _allocationImage(lines, target, base);
    }
  }
  return lines.length - start;
}

typedef _Init = ({int alias, int first, int second});

/// Use the native caller's operands as the specification. A branch target
/// or a store of the copied object itself must end the opportunity.
_Init _initializeSite(Assembler a, int base, int index) {
  final arm = a is Arm64Assembler;
  final source = arm ? 19 : 3, other = arm ? 27 : 14, alias = arm ? 22 : 12;
  void store(int r, int address, int k) {
    switch (a) {
      case Arm64Assembler():
        a.store(r, address, k);
      case X64Assembler():
        a.store(r, Memory(address, offset: k));
    }
  }

  if (base == 104 && index < 2) {
    if (index == 1) a.mov(alias, 0);
    final to = index == 1 ? alias : 0;
    final at = a.offset;
    if (index == 1) store(other, to, 16);
    store(source, to, 8);
    if (a.offset != at) throw StateError('Initializer still follows the grant');
    return (alias: to, first: source, second: index == 1 ? other : 0);
  }
  if (base == 384 && index < 2) {
    if (index == 0) {
      a.bind(CodeLabel());
    } else {
      store(other, 0, 16);
      a.mov(alias, 0);
    }
    final at = a.offset;
    store(index == 0 ? source : alias, index == 0 ? 0 : alias, 8);
    if (a.offset == at) throw StateError('An unmovable store disappeared');
    if (index == 1) return (alias: alias, first: 0, second: other);
  }
  return (alias: 0, first: 0, second: 0);
}

void _allocationImage(List<String> lines, Target target, int base) {
  final arm = target.architecture == .arm64;
  final Assembler a = arm ? Arm64Assembler() : X64Assembler();
  final assembly = ProgramAssembly(target);
  final frame = assembly.frame(48, 1, {});
  final isolated = {heapState: base};
  final inputs = [(1, 8), (2, 8), (3, 8), (2, 1)];
  final sites = <(int, int, int, String)>[];
  final writes = <_Init>[];
  final far = CodeLabel();
  a.jump(far);
  for (final (fields, weight) in inputs) {
    final bytes = HeapLayout(fields, []).bytes;
    final name = HeapEntry.allocation(bytes, references: null).symbol;
    final binding = HeapEntry.entries.singleWhere((e) => e.symbol == name);
    if (binding.declaration != fixedAllocations[8 * (fields + 1)] ||
        binding.words != 1) {
      throw StateError('Expected a single tag argument for $fields fields');
    }
    final from = a.offset;
    final pc = ProgramAssembly.call(
      a,
      isolated,
      weight,
      name,
      1,
      (s, _) => throw StateError('Expected a fixed heap call to $s'),
    );
    frame.safepoint(pc, [.inSlot(sites.length)]);
    sites.add((from, a.offset, pc, name));
    writes.add(_initializeSite(a, base, writes.length));
    if (base == 0) a.ret();
  }
  for (var i = 0; i < 128; i++) {
    a.breakpoint();
  }
  a
    ..bind(far)
    ..ret();
  final built = a.finish({'anchor': 0});
  int finalPc(int pc) => built.finalOffset?.call(pc) ?? pc;
  final (section, maps) = _finishSites(assembly, built, isolated, inputs, {
    for (final (_, _, _, symbol) in sites) symbol,
  });
  final trace = _HeapTrace(arm ? 4 : 1, target.system == .linux)
    ..data(heapSafepoints, maps);
  for (final (index, (from, to, point, name)) in sites.indexed) {
    final lo = finalPc(from), hi = finalPc(to);
    final pc = finalPc(point);
    final call = section.relocations.singleWhere((r) => r.offset + 4 == pc);
    if (call.symbol != name ||
        call.kind != (arm ? RelocationKind.call26 : RelocationKind.call32)) {
      throw StateError('Unexpected allocation target');
    }
    final at = trace.call(lookupFrame, [pc]);
    final map = [trace.load(at, 1), trace.load(at + 1, 1)];
    final (fields, weight) = inputs[index];
    final fast = weight == 8 && fields <= 2;
    final miss = pc - (arm ? 4 : 5);
    final init = writes[index];
    final bytes = Uint8List.fromList([
      ...section.bytes.getRange(lo, hi),
      if (fast) ..._missCode(section.bytes, arm, pc, init),
    ]);
    _checkSite(
      lines,
      arm,
      base,
      fields,
      fast ? miss - hi : 0,
      5 - index,
      init,
      fast,
      arm ? Uint32List.sublistView(bytes) : bytes,
      pc - lo,
      map,
    );
  }
}

/// The unconditional jump after the call can have either x64 width.
Iterable<int> _missCode(Uint8List code, bool arm, int pc, _Init init) {
  final jump = pc + (init.first != 0 ? 4 : 0) + (init.second != 0 ? 4 : 0);
  if (arm) return code.getRange(pc - 4, jump + 4);
  return code.getRange(pc - 5, jump + (code[jump] == 0xeb ? 2 : 5));
}

(TextSection, Uint8List) _finishSites(
  ProgramAssembly assembly,
  Assembly built,
  Map<String, int> isolated,
  List<(int, int)> inputs,
  Set<String> names,
) {
  final heap = ManagedHeap.forCalls(
    names,
    (h) {
      for (final (fields, _) in inputs) {
        h.classes[fields] = HeapLayout(fields, []);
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
  return (object.text, data[heapSafepoints]!);
}

void _checkSite(
  List<String> lines,
  bool arm,
  int base,
  int fields,
  int gap,
  int root,
  _Init init,
  bool fast,
  List<int> code,
  int pc,
  List<int> map,
) {
  void check(List<int> words, int address, List<int> reads, bool ok) {
    lines.add(
      'example : allocation.site $arm $base $fields $gap $root '
      '${init.alias} ${init.first} ${init.second} $fast '
      '$words $address $reads = $ok := by decide +kernel',
    );
  }

  check(code, pc, map, true);
  if (fast && fields == 2 && base == 104) {
    check(code, pc + (arm ? 4 : 1), map, false);
    check(code, pc, [map.first + 1, 0], false);
    check([...code]..[arm ? 4 : 14] ^= arm ? 32 : 1, pc, map, false);
    check([...code]..last ^= 1, pc, map, false);
    // Change only the value written after collection.
    check(
      [...code]..[arm ? code.length - 2 : code.length - 7] ^= arm ? 1 : 8,
      pc,
      map,
      false,
    );
    check(
      [...code]..[arm ? 7 : code.length - 11] ^= arm ? 1024 : 8,
      pc,
      map,
      false,
    );
  }
}

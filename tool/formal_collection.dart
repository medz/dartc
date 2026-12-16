part of 'formal.dart';

// A word with no consumer, the result of a load with two consumers
// and a returned word exercise the same selector used for call roots.
int _operandUses(List<String> lines) {
  const name = (library: 'formal', name: 'operations');
  const sink = (library: 'formal', name: 'observe');
  final f = WordBuilder(name), b = f.block(4);
  final [owner, addr, callback, x] = b.parameters;
  final ignored = b.add(LoadReference(owner, 8));
  final data = b.add(LoadWord(addr, .word));
  final sum = b.add(AddI64(x, data));
  final actions = [
    b.add(CallDirect(sink, [data])),
    b.add(StoreWord(addr, x, .word)),
    b.add(RetainReference(owner)),
    b.add(CallAddress(callback, [x])),
  ];
  b.end = Return(sum);
  final body = f.finish(signature: const CallSignature(references: {0}));
  verifyLir(body, {name: 4, sink: 1});
  final alloc = Allocation(body);
  final ops = body.blocks.single.definitions;
  final defs = [for (final (id, _) in ops) id.index];
  // Use the caller's operands, independent of the allocator's use counts.
  final inputs = [owner, addr, x, data, data, addr, x, owner, callback, x, sum];
  final reads = [for (final v in inputs) v.index];
  final kept = [
    for (final (id, op) in ops)
      if (alloc.needed(id, op)) id.index,
  ];
  final events = [for (final v in actions) v.index];
  void check(List<int> actual, bool ok) => lines.add(
    'example : collection.needed $defs $reads $events $actual = $ok := by decide +kernel',
  );
  check(kept, true);
  for (final v in kept) {
    check([...kept]..remove(v), false);
  }
  check([ignored.index, ...kept], false);
  return kept.length;
}

/// Each load before the call has a use after it. The scalar load is live
/// too, so tracing every live word cannot pass this case.
/// Only the scope of the first field keeps it alive. The other fields
/// have explicit uses after the collecting call.
LirFunction _holding(int live, {required bool retain}) {
  const id = (library: 'formal', name: 'hold');
  const base = ValueId(0), other = ValueId(1), skipped = ValueId(2);
  final ops = <(ValueId, MirOp)>[];
  ValueId add(MirOp op) {
    final index = ValueId(ops.length + 3);
    ops.add((index, op));
    return index;
  }

  final scalar = add(ClassTag(base));
  final fields = [
    for (var i = 0; i < live; i++) add(ReadField(base, i, reference: true)),
  ];
  add(
    StaticCall(rememberStore, [
      other,
    ], signature: const CallSignature(references: {0})),
  );
  final object = add(
    StaticCall(allocateObject, [
      add(IntLiteral(1)),
      add(IntLiteral(32)),
    ], signature: const CallSignature(returnsReference: true)),
  );
  var result = add(IntAdd(add(ClassTag(object)), scalar));
  for (final value in fields.skip(1)) {
    result = add(IntAdd(result, add(ClassTag(value))));
  }
  // An unused read of the earlier argument must not keep it alive.
  // The first field has an explicit lifetime through the call.
  add(ReadField(other, 0));
  if (retain) add(KeepAlive(fields.first));
  final body = MirFunction(id, [
    BasicBlock(
      BlockId(0),
      [base, other],
      const [],
      Branch(base, Edge(BlockId(1)), Edge(BlockId(2))),
    ),
    BasicBlock(BlockId(1), const [], ops, Return(result)),
    BasicBlock(BlockId(2), const [], [
      (skipped, ClassTag(other)),
    ], Return(skipped)),
  ], signature: const CallSignature(references: {0, 1}));
  const arities = {id: 2, rememberStore: 1, allocateObject: 2};
  verifyMir(body, .frontend, arities);
  final fn = body.optimize().lower(
    heapCalls: const (
      collecting: {allocateObject},
      retainingNothing: {},
      givingBack: {},
    ),
  );
  verifyLir(fn, arities);
  final loads = fn.indexDefinitions().values.whereType<LoadWord>();
  if (!loads.any(
    (op) => op.address == fn.parameters.last && op.width == .word,
  )) {
    throw StateError('Missing discarded load');
  }
  return fn;
}

/// Use the offset just after the actual call instruction. Both relocations
/// start four bytes before that address, including x64's displacement.
(Safepoint, Safepoint, _StackEvidence) _emittedFrames(
  _HeapTrace machine,
  int n, {
  required bool retain,
}) {
  Fragment emit(LirFunction fn) {
    final isolated = {heapState: 128};
    String name(Declaration d) => d.name;
    return machine.unit == 4
        ? arm.compileFunction(fn, fn.declaration.name, name, isolated: isolated)
        : compileFunction(fn, fn.declaration.name, name, isolated: isolated);
  }

  final caller = _holding(n, retain: retain);
  final raw = TextSection.assemble([
    for (final fn in machine.code.values)
      if (fn == machine.code[allocateObject] ||
          fn.blocks.any(
            (b) => b.definitions.any(
              (d) =>
                  d.$2 is CallDirect &&
                  (d.$2 as CallDirect).target == collectGarbage,
            ),
          ))
        emit(fn),
    emit(caller),
  ], prefix: TextSection(Uint8List(0x400), const {}, const []));
  // A caller that reports every call also supplies a return to a leaf.
  final leaf = raw.relocations.singleWhere(
    (r) => r.kind.isCall && r.symbol == rememberStore.name,
  );
  final code = TextSection.assemble(
    const [],
    prefix: raw,
    prefixMaps: [...raw.safepoints, Safepoint(leaf.offset + 4, const [])],
    leaves: {rememberStore.name},
  );
  if (code.safepoints.any((p) => p.offset == leaf.offset + 4)) {
    throw StateError('Return from a leaf retained.');
  }
  Safepoint at(Declaration target) {
    final use = code.relocations.singleWhere(
      (r) => r.kind.isCall && r.symbol == target.name,
    );
    return code.safepoints.singleWhere((s) => s.offset == use.offset + 4);
  }

  return (
    at(collectGarbage),
    at(allocateObject),
    _machineRoots(machine.unit, code, caller),
  );
}

enum _Fault() {
  omit,
  spill,
  lastSpill,
  save,
  scope,
}

extension on _HeapTrace {
  /// Use FP-relative distances from the machine instructions even in
  /// negative controls. The synthetic outer caller owns a 2 KiB local.
  void stack(int live, List<int> addresses, {_Fault? fault}) {
    const frame = _HeapTrace.frame, text = _HeapTrace.text;
    final (inner, caller, machine) = _emittedFrames(
      this,
      live,
      retain: fault != _Fault.scope,
    );
    final wide = Safepoint(caller.offset + unit * 300, const [2048]);
    final locations = [
      for (final offset in machine.inputs) machine.locations[offset]!,
      12288 - 2048,
    ];
    final origin = caller.registers.first;
    final saves = {...inner.saved};
    final regs = [...caller.registers], spills = [...caller.slots];
    switch (fault) {
      case _Fault.omit:
        (spills.isEmpty ? regs : spills).removeAt(0);
      case _Fault.spill:
        spills[0] += 1024;
      case _Fault.lastSpill:
        spills.last += 1024;
      case _Fault.save:
        saves[origin] = saves[origin]! + 1024;
      case _Fault.scope || null:
        break;
    }
    final plans = [
      Safepoint(
        inner.offset,
        inner.slots,
        registers: inner.registers,
        saved: saves,
      ),
      Safepoint(caller.offset, spills, registers: regs, saved: caller.saved),
      wide,
    ];
    List<int> bank(Map<int, int> values) => [
      for (var i = 0; i < machine.callee.length; i++) values[i] ?? 0,
    ];
    framePlan =
        '⟨$live, ${machine.inputs}, $locations, ${machine.callee}, ${bank(saves)}, '
        '${machine.caller}, ${bank(caller.saved)}, $spills⟩';
    final uses = FrameUses();
    for (final p in plans) {
      uses.include(p.slots, p.registers, p.saved);
    }
    final maps = FrameTable(unit, uses: fixed ? uses : null);
    for (final p in plans) {
      maps.add(p.offset, p.slots, p.registers, p.saved);
    }
    data(heapSafepoints, maps.finish());
    for (final (i, p) in plans.indexed) {
      final record = frame + i * 4096;
      store(record, record + 4096);
      store(record + 8, text + p.offset);
    }
    store(frame + 12288 + 8, text + 0x4000);
    slots.clear();
    for (final (i, slot) in locations.indexed) {
      slots.add(frame + slot);
      final source = i == machine.inputs.length
          ? live
          : machine.inputs[i] ~/ 8 - 1;
      store(frame + slot, addresses[source]);
    }
  }
}

/// Follow a cycle through inline scan plans and through descriptor loads.
/// A scalar word holds the address of an unrelated third allocation.
void _fixedFields(List<String> lines, int unit, bool linux) {
  for (final (a, b) in [
    (HeapLayout(3, []), HeapLayout(3, [])),
    (HeapLayout(2, [1]), HeapLayout(2, [1])),
    (HeapLayout(2, [0]), HeapLayout(3, [1])),
    (HeapLayout(2, [0, 1]), HeapLayout(2, [0, 1])),
    (HeapLayout(4, [1, 2, 3]), HeapLayout(4, [1, 2, 3])),
    (HeapLayout(3, [0, 2]), HeapLayout(4, [1, 2])),
  ]) {
    final m = _HeapTrace(unit, linux, shapes: {1: a, 2: b});
    final objects = [m.allocate(1), m.allocate(2), m.allocate(1)];
    final widths = [a.bytes, b.bytes, a.bytes];
    final offsets = [<int>[], <int>[]], marks = <int>[];
    final edges = <(int, int)>[];
    for (final (i, p) in objects.indexed) {
      m.objects[p] = i;
      if (i == 2) continue;
      final shape = i == 0 ? a : b;
      for (var k = 0; k < shape.fields; k++) {
        final next = shape.references.contains(k) ? 1 - i : 2;
        m.store(p + 8 + k * 8, objects[next]);
      }
      if (shape.references.isNotEmpty) edges.add((i, 1 - i));
    }
    m.stack(1, [objects.first, objects.first]);
    m.observeBytes = (owner, p, bytes) {
      if (owner != collectGarbage || bytes != 8) return;
      for (final (i, reads) in offsets.indexed) {
        final off = p - objects[i];
        if (off >= 8 && off < widths[i]) reads.add(off);
      }
    };
    m.observeMark = (at) => marks.add(m.objects[at - 4]!);
    final before = _snapshot(m, objects, widths);
    m.call(collectGarbage, []);
    final after = _snapshot(m, objects, widths);
    lines.add(
      'example : collection.accepts [0,0] $edges '
      '⟨${m.reads}, $marks, $before, $after, ${m._state(64)}⟩ = true := by decide +kernel',
    );
    for (final (i, shape) in [a, b].indexed) {
      final reads = offsets[i];
      final check = 'scanned ${shape.fields} ${shape.references}';
      lines.add('example : $check $reads = true := by decide +kernel');
      if (reads.isNotEmpty) {
        final shifted = [reads.first + 8, ...reads.skip(1)];
        lines.add('example : $check $shifted = false := by decide +kernel');
      }
    }
  }
}

/// Include every word of each object, even fields the collector skips.
List<List<int>> _snapshot(_HeapTrace m, List<int> objects, List<int> bytes) => [
  for (final (i, address) in objects.indexed)
    [for (var j = 0; j < bytes[i]; j += 8) m.load(address + j)],
];

void _observe(
  List<String> lines,
  _HeapTrace m,
  List<int> roots,
  List<(int, int)> edges,
  List<int> addresses,
  List<int> bytes,
  bool ok,
) {
  final before = _snapshot(m, addresses, bytes);
  m.call(collectGarbage, []);
  for (var i = 0; i < addresses.length; i++) {
    m.allocate(2);
  }
  final after = _snapshot(m, addresses, bytes);
  lines.add(
    'example : collection.accepts $roots $edges '
    '⟨${m.reads}, ${m.visited}, $before, $after, ${m._state(64)}⟩ = $ok := by decide +kernel',
  );
}

/// The graph has a cycle, a variable tail and an object reachable solely
/// through a scalar lookalike. No source of roots is derived from the trace.
int _collections(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _fixedFields(lines, unit, linux);
    // The first two headers share a line. Mark and trace exactly the
    // selected objects even when the occupied line is the same.
    for (final roots in [
      [0, 1],
      [0, 2],
      [1, 2],
    ]) {
      final m = _HeapTrace(unit, linux);
      final objects = [for (var i = 0; i < 3; i++) m.allocate(2)];
      for (final (i, p) in objects.indexed) {
        if (p != _HeapTrace.arena + i * 16) throw StateError('Not adjacent.');
        m.objects[p] = i;
        m.store(p + 8, 700 + i);
      }
      m.stack(1, [for (final i in roots) objects[i]]);
      _observe(lines, m, roots, [], objects, [16, 16, 16], true);
      m._stamp(lines, [for (final i in roots) (i * 16, i * 16 + 16)], 0);
    }
    for (final n in [1, 4, 10, 17]) {
      for (final fault in [
        null,
        _Fault.omit,
        if (n == 17) ...[
          _Fault.spill,
          _Fault.lastSpill,
          _Fault.save,
          _Fault.scope,
        ],
      ]) {
        final m = _HeapTrace(unit, linux);
        final roots = List.generate(n + 1, (i) => i);
        final a = [
          for (final _ in roots) m.allocate(1),
          m.allocate(3, 2),
          m.allocate(1),
          m.allocate(2),
        ];
        final bytes = [for (final _ in roots) 32, 40, 32, 16];
        final tail = roots.length;
        final edges = [(0, tail), (tail, tail + 1), (tail + 1, 0)];
        for (final (i, address) in a.indexed) {
          m.objects[address] = i;
          if (i != tail && i < tail + 2) {
            m.store(address + heapFormat.offsetOf(1), 1000 + i);
          }
        }
        m.store(a[0] + heapFormat.offsetOf(2), a[tail]);
        m.store(a[0] + heapFormat.offsetOf(1), a.last);
        m.store(a[tail] + heapFormat.payload + 8, a[tail + 1]);
        m.store(a[tail + 1] + heapFormat.offsetOf(0), a.first);
        m.stack(n, a, fault: fault);
        _observe(lines, m, roots, edges, a, bytes, fault == null);
        lines.add(
          'example : collection.coversFrame ${m.framePlan} ${m.readAt} = ${fault == null} := by decide +kernel',
        );
        if (n == 17 && fault == null) {
          lines.add(
            'example : (let p : collection.FramePlan := ${m.framePlan}; '
            'collection.coversFrame { p with slots := p.slots.reverse } '
            '${m.readAt}) = false := by decide +kernel',
          );
        }
        if (m.visited.contains(tail + 2)) throw StateError('Traced scalar.');
      }
    }
    for (final operation in [rememberStore, _storeBody.declaration, null]) {
      _oldStore(lines, _HeapTrace(unit, linux, fixed: true), operation);
    }
  }
  return lines.length - start;
}

final _storeBody = MirFunction(
  (library: 'check', name: 'store'),
  [
    BasicBlock(
      BlockId(0),
      [ValueId(0), ValueId(1)],
      [
        (ValueId(2), WriteField(ValueId(0), 0, ValueId(1), reference: true)),
        (ValueId(3), IntLiteral(0)),
      ],
      Return(ValueId(3)),
    ),
  ],
  signature: const CallSignature(references: {0, 1}),
).lower();

/// One old root stays untouched. A second full trace or a duplicate
/// remembered entry would visit an extra object.
void _oldStore(List<String> lines, _HeapTrace m, Declaration? operation) {
  final remember = operation != null;
  m.code[_storeBody.declaration] = _storeBody;
  final a = [m.allocate(1), m.allocate(1)];
  m.objects.addAll({a.first: 0, a.last: 1});
  m.stack(1, a);
  final index = operation == _storeBody.declaration ? 1 : 0;
  final owner = a[index], reads = <int>[], pushes = <int>[];
  final flags = <int>[], colors = <int>[];
  void sample() {
    flags.add(m.load(owner + 4, 1));
    colors.add(m.load(owner + 5, 1));
  }

  void write(int value) {
    final stores = <int>[];
    m.observeStore = (at) {
      if (at >= m._state(youngCursor)) stores.add(at);
    };
    if (operation == _storeBody.declaration) {
      m.call(_storeBody.declaration, [owner, value]);
    } else {
      m.store(owner + heapFormat.offsetOf(0), value);
      if (remember) m.call(rememberStore, [owner]);
    }
    m.observeStore = null;
    pushes.addAll(stores.map(m.load));
    sample();
  }

  write(0);
  final marks = <int>[];
  m.observeMark = marks.add;
  m.call(collectGarbage, []);
  m.observeMark = null;
  marks.sort();
  m.reads.clear();
  final n = m.visited.length;
  a.add(m.allocate(2));
  m.objects[a.last] = 2;
  m.store(a.last + heapFormat.offsetOf(0), 42);
  sample();
  m.observeLoad = (_, at) {
    if (at >= _HeapTrace.arena) reads.add(at);
  };
  write(a.last);
  write(a.last);
  m.observeLoad = null;
  _observe(lines, m, [0, 1], [(index, 2)], a, [32, 32, 16], remember);
  sample();
  lines.add(
    'example : collection.barrier ${a.first} ${a[1]} $owner ${m._state(64)} '
    '$marks $reads $flags $colors $pushes = $remember := by decide +kernel',
  );
  if (m.visited.length != n + (remember ? 2 : 0)) {
    throw StateError('Unexpected young trace: ${m.visited.skip(n)}');
  }
}

/// Build two live ranges separated by a dead array. Fill the first grant,
/// then take the next one up to the end of the arena. A one-byte overlap
/// would corrupt the second live header on the following allocation.
int _checkRefills(List<String> lines) {
  var count = 0;
  for (final (prefix, gap, offset) in [
    (1, 1, 0),
    (7, 8, 8),
    (8, 9, 48),
    (9, 7, 112),
    (17, 15, 120),
  ]) {
    final m = _HeapTrace(4, false);
    int state(int offset) =>
        m.load(_HeapTrace._symbols[heapState]! + offset) - _HeapTrace.arena;
    int array(int bytes) => m.allocate(3, (bytes - heapFormat.payload) ~/ 8);
    final left = prefix * 128 - 8;
    final first = array(left);
    // The live bytes increase on both walks. Predict the end of each
    // arena from the roots rather than using a returned grant as a bound.
    const chunk = 65536;
    var budget = chunk;
    int capacity(int live) {
      // The roots here never reach the first 32 KiB of live storage.
      budget = min(budget + 8 * live, 8 * chunk + live ~/ 8);
      final total = live + budget;
      return (total + chunk - 1) ~/ chunk * chunk;
    }

    m.objects[first] = 0;
    m.stack(1, [first, first]);
    m.call(collectGarbage, []);
    if (state(youngLimit) != capacity(left)) {
      throw StateError('Unexpected first grant after the live prefix.');
    }
    array(gap * 128 + offset);
    final second = array(128);
    m.objects[second] = 1;
    m.stack(1, [first, second]);
    final right = second - _HeapTrace.arena;
    final live = [(0, left), (right, right + 128)];
    final cap = capacity(left + 128);
    void check(int lo, int hi, bool valid) {
      lines.add(
        'example : collection.reusable $cap $live ($lo,$hi) = $valid := by decide +kernel',
      );
    }

    m.call(collectGarbage, []);
    final lo = state(youngCursor), hi = state(youngLimit);
    if (hi != right - right % 32) throw StateError('Unused prefix at $hi.');
    check(lo, hi, true);
    check(lo, right + 1, false);
    array(hi - lo);
    final next = m.allocate(2) - _HeapTrace.arena;
    final limit = state(youngLimit);
    if (limit != cap) throw StateError('Wrong last grant end $limit.');
    check(next, limit, true);
    check(next, cap + 1, false);
    count += 2;
  }
  return count;
}

/// Cross both radix boundaries using known slot widths. A narrow slot
/// takes one byte and a wide one takes five. Each plan ends in a stop.
int _frameIndex(List<String> lines) {
  final plans = <int, List<int>>{
    0: [8],
    // Seven pairs cover slots 1..56. One more slot and 22
    // wide offsets make 125 bytes before the stop.
    2: [
      for (var i = 1; i <= 57; i++) i * 8,
      for (var i = 128; i < 150; i++) i * 8,
    ],
    128: [16],
    130: [8, 16, for (var i = 0; i < 3250; i++) 2048 + i * 8],
    16383: [],
    16384: [24],
  };
  const slices = [
    [(0, 0), (126, 2), (253, 128), (254, 130), (509, 16383), (511, 16384)],
    <(int, int)>[],
    <(int, int)>[],
    [(0, 16384), (127, 16384), (128, 0), (129, 2), (130, 2)],
  ];
  var count = 0;
  for (final unit in [1, 4]) {
    final width = 2048 ~/ unit;
    final machine = _HeapTrace(unit, true);
    final table = FrameTable(unit);
    final queries = <int>{width, 2 * width, 4 * width};
    for (final (i, row) in slices.indexed) {
      for (final (pc, plan) in row) {
        final key = i * width + pc;
        table.add(key * unit, plans[plan]!, const [], const {});
        queries.addAll([key, key + 1, key + 127]);
      }
    }
    final bytes = table.finish();
    machine.data(heapSafepoints, bytes);
    final data = ByteData.sublistView(bytes);
    final header = 4 * (slices.length + 2);
    final directory = [
      for (var i = 0; i < header; i += 4) data.getUint32(i, Endian.little),
    ];
    final keys = bytes.sublist(header, bytes.length - 16386);
    final observed = [
      for (final pc in queries) (pc, machine.call(lookupFrame, [pc * unit])),
    ];
    final results = [
      for (final (pc, at) in observed)
        (pc, at == 0 ? 0 : at - _HeapTrace._symbols[heapSafepoints]!),
    ];
    final claim = 'frame_index.accepts ${unit == 4} $slices $directory';
    lines.add('example : $claim $keys $results = true := by decide +kernel');
    // Corrupt a plan digit while preserving every call distance.
    keys[keys.indexWhere((b) => b >= 128)] ^= 1;
    lines.add('example : $claim $keys $results = false := by decide +kernel');
    count += results.length;
  }
  return count;
}

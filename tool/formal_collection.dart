part of 'formal.dart';

/// Executes the allocator, map reader and collector LIR. Memory is sparse so
/// the generated code can use the same addresses as it does after mmap.
final class _HeapTrace(
  final int unit,
  final bool linux, {
  final bool fixed = false,
}) {
  static const _map = (library: 'libc', name: 'mmap');
  static const arena = 1 << 28, frame = 1 << 17, text = 1 << 18;
  static const _symbols = {
    heapState: 4096,
    heapLayouts: 8192,
    heapSafepoints: 16384,
    'anchor': text,
  };
  static final layouts = {
    1: HeapLayout(3, [0, 2]),
    2: HeapLayout(1, []),
    3: HeapLayout(0, [], stride: 8),
  };
  late final classes = fixed ? {1: layouts[1]!, 2: layouts[2]!} : layouts;
  late final code = {
    for (final f in heapServices(
      (
        map: _map,
        abort: (library: 'libc', name: 'abort'),
        anonymous: linux ? 32 : 4096,
      ),
      anchor: 'anchor',
      instructionBytes: unit,
      everyAllocation: false,
      remembers: true,
      initializes: true,
      layouts: classes.values,
    ))
      f.declaration: f,
  };
  final _memory = <int, int>{};
  final slots = <int>{}, objects = <int, int>{};
  final reads = <int>[], visited = <int>[];
  final grants = <int>[];
  var _sp = frame;

  this {
    data(heapLayouts, HeapLayout.encode(classes));
    call(collectGarbage, const []);
  }

  void data(String symbol, Uint8List bytes) {
    final start = _symbols[symbol]!;
    for (final (i, byte) in bytes.indexed) {
      _memory[start + i] = byte;
    }
  }

  int store(int at, int value, [int n = 8]) {
    if (at == _symbols[heapState]! + youngCursor) {
      grants.add(value - load(at));
    }
    for (var i = 0; i < n; i++) {
      _memory[at + i] = (value >> (8 * i)) & 255;
    }
    return value;
  }

  int load(int at, [int n = 8]) {
    var result = 0;
    for (var i = n - 1; i >= 0; i--) {
      result = (result << 8) | (_memory[at + i] ?? 0);
    }
    return result;
  }

  int _read(int at, AccessWidth width) {
    final value = load(at, width.bytes);
    if (slots.contains(at)) reads.add(objects[value]!);
    if (width == heapFormat.tagWidth && objects.containsKey(at)) {
      visited.add(objects[at]!);
    }
    return value;
  }

  int call(Declaration id, List<int> args) {
    if (id == _map) return arena;
    final fn = code[id]!;
    final before = _sp;
    final values = <ValueId, int>{};
    int read(ValueId v) => values[v]!;
    final blocks = {for (final b in fn.blocks) b.id: b};
    var block = fn.blocks.first;
    while (true) {
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
      for (final (v, op) in block.definitions) {
        final a = operandsOf(op).map(read).toList();
        values[v] = switch (op) {
          ConstI64(:final bits) => bits,
          DataAddress(:final symbol) => _symbols[symbol]!,
          FrameAddress() => frame,
          CopyI64() => a.single,
          LoadReference(:final offset) => _read(a.single + offset, .word),
          StackSpace(:final bytes) => _sp -= bytes,
          LoadWord(:final offset, :final width) => _read(
            a.single + offset,
            width,
          ),
          StoreWord(:final offset, :final width) => store(
            a.first + offset,
            a.last,
            width.bytes,
          ),
          CallDirect(:final target) => call(target, a),
          _ => _calculate(op, a),
        };
      }
      final end = block.end;
      if (end is Return) {
        _sp = before;
        return read(end.value);
      }
      final edge = switch (end) {
        Jump(:final edge) => edge,
        Branch(:final condition, :final yes, :final no) =>
          read(condition) != 0 ? yes : no,
        Return() => throw StateError('unreachable'),
      };
      args = edge.arguments.map(read).toList();
      block = blocks[edge.block]!;
    }
  }

  int allocate(int tag, [int elements = 0]) {
    final shape = layouts[tag]!;
    final address = call(allocateObject, [
      tag,
      shape.bytes + elements * shape.stride,
    ]);
    if (shape.stride != 0) store(address + heapFormat.count, elements);
    return address;
  }
}

/// Each load before the call has a use after it. The scalar load is live
/// too, so tracing every live word cannot pass this case.
LirFunction _holding(int live) {
  final f = WordBuilder((library: 'formal', name: 'hold'));
  final entry = f.block(2), b = f.block(), skipped = f.block();
  final [base, other] = entry.parameters;
  entry.end = Branch(base, b.edge(), skipped.edge());
  skipped.end = Return(skipped.add(LoadWord(other, .word)));
  final values = [
    b.add(LoadWord(base, .word)),
    for (var i = 1; i <= live; i++) b.add(LoadReference(base, 8 * i)),
  ];
  b.add(CallDirect(rememberStore, [other]));
  var result = b.add(
    CallDirect(
      allocateObject,
      [b.number(1), b.number(32)],
      collects: true,
      signature: const CallSignature(returnsReference: true),
    ),
  );
  for (final v in values) {
    result = b.add(AddI64(result, v));
  }
  b.end = Return(result);
  return f.finish(signature: const CallSignature(references: {1}));
}

/// Use the offset just after the actual call instruction. Both relocations
/// start four bytes before that address, including x64's displacement.
(Safepoint, Safepoint) _emittedFrames(_HeapTrace machine, int n) {
  Fragment emit(LirFunction fn) {
    final isolated = {heapState: 128};
    String name(Declaration d) => d.name;
    return machine.unit == 4
        ? arm.compileFunction(fn, fn.declaration.name, name, isolated: isolated)
        : compileFunction(fn, fn.declaration.name, name, isolated: isolated);
  }

  final caller = _holding(n);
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
  final code = raw.withSafepoints(
    [...raw.safepoints, Safepoint(leaf.offset + 4, const [])],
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

  return (at(collectGarbage), at(allocateObject));
}

extension on _HeapTrace {
  /// Materialize an allocator, its caller and a root at a wide displacement
  /// in the outer frame. Exercise both a direct and a shared directory.
  void stack(int live, List<int> addresses, {required bool omit}) {
    const frame = _HeapTrace.frame, text = _HeapTrace.text;
    final (inner, caller) = _emittedFrames(this, live);
    final wide = Safepoint(caller.offset + unit * 300, const [2048]);
    final locations = [
      for (final r in caller.registers) frame + 4096 - inner.saved[r]!,
      for (final slot in caller.slots) frame + 8192 - slot,
      frame + 12288 - wide.slots.single,
    ];
    final plans = [inner, caller, wide];
    final uses = FrameUses();
    for (final p in plans) {
      uses.include(p.slots, p.registers, p.saved);
    }
    final maps = FrameTable(unit, uses: fixed ? uses : null);
    for (final p in plans) {
      final drop = omit && p == caller;
      maps.add(
        p.offset,
        drop && p.slots.isNotEmpty ? p.slots.sublist(1) : p.slots,
        drop && p.slots.isEmpty ? p.registers.sublist(1) : p.registers,
        p.saved,
      );
    }
    if (live > 3) {
      for (var i = 1; i <= 10; i++) {
        maps.add(
          wide.offset + i * unit,
          caller.slots,
          caller.registers,
          caller.saved,
        );
      }
    }
    data(heapSafepoints, maps.finish());
    for (final (i, p) in plans.indexed) {
      final record = frame + i * 4096;
      store(record, record + 4096);
      store(record + 8, text + p.offset);
    }
    store(frame + 12288 + 8, text + 0x4000);
    for (final (i, slot) in locations.indexed) {
      slots.add(slot);
      store(slot, addresses[i]);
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
    '⟨${m.reads}, ${m.visited}, $before, $after⟩ = $ok := by decide +kernel',
  );
}

/// The graph has a cycle, a variable tail and an object reachable solely
/// through a scalar lookalike. No source of roots is derived from the trace.
int _collections(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    for (final n in [1, 4, 10, 17]) {
      for (final omit in [false, true]) {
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
        m.stack(n, a, omit: omit);
        _observe(lines, m, roots, edges, a, bytes, !omit);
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

/// The second root is old and untouched. A second full trace or a duplicate
/// remembered entry would visit an extra object.
void _oldStore(List<String> lines, _HeapTrace m, Declaration? operation) {
  final remember = operation != null;
  m.code[_storeBody.declaration] = _storeBody;
  final a = [m.allocate(1), m.allocate(1)];
  m.objects.addAll({a.first: 0, a.last: 1});
  m.stack(1, a, omit: false);
  m.call(collectGarbage, []);
  m.reads.clear();
  final n = m.visited.length;
  a.add(m.allocate(2));
  m.objects[a.last] = 2;
  m.store(a.last + heapFormat.offsetOf(0), 42);
  for (var i = 0; i < 2; i++) {
    if (operation == _storeBody.declaration) {
      m.call(_storeBody.declaration, [a.first, a.last]);
    } else {
      m.store(a.first + heapFormat.offsetOf(0), a.last);
      if (remember) m.call(rememberStore, [a.first]);
    }
  }
  _observe(lines, m, [0, 1], [(0, 2)], a, [32, 32, 16], remember);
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
    // Keep the prefix through a first walk. Its survivor budget can
    // grow the initial arena. Measure the empty suffix before splitting it.
    m.objects[first] = 0;
    m.stack(1, [first, first], omit: false);
    m.call(collectGarbage, []);
    final cap = state(youngLimit);
    array(gap * 128 + offset);
    final second = array(128);
    m.objects[second] = 1;
    m.stack(1, [first, second], omit: false);
    final right = second - _HeapTrace.arena;
    final live = [(0, left), (right, right + 128)];
    void check(int lo, int hi, bool valid) {
      lines.add(
        'example : collection.reusable $cap $live ($lo,$hi) = $valid := by decide +kernel',
      );
    }

    m.call(collectGarbage, []);
    final lo = state(youngCursor), hi = state(youngLimit);
    if (hi != right - right % 16) throw StateError('Unused prefix at $hi.');
    check(lo, hi, true);
    check(lo, right + 1, false);
    array(hi - lo);
    final next = m.allocate(2) - _HeapTrace.arena;
    check(next, state(youngLimit), true);
    check(next, cap + 1, false);
    count += 2;
  }
  return count;
}

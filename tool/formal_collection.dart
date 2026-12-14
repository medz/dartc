part of 'formal.dart';

/// Executes the allocator, map reader and collector LIR. Memory is sparse so
/// the generated code can use the same addresses as it does after mmap.
final class _HeapTrace(
  final int unit,
  final bool linux, {
  final bool fixed = false,
  final bool observers = false,
  final bool nativeResources = false,
}) {
  static const _abort = (library: 'libc', name: 'abort');
  static const _map = (library: 'libc', name: 'mmap');
  static const arena = 1 << 28, frame = 1 << 17, text = 1 << 18;
  static const _symbols = {
    heapState: 4096,
    heapLayouts: 4096 + heapStateBytes,
    heapSafepoints: 1 << 16,
    'anchor': text,
  };
  static final layouts = {
    1: HeapLayout(3, [0, 2]),
    2: HeapLayout(1, []),
    3: HeapLayout(0, [], stride: 8),
  };
  late final classes = {
    1: layouts[1]!,
    2: layouts[2]!,
    if (!fixed) 3: layouts[3]!,
    if (!fixed) 7: HeapLayout(0, [], stride: 1),
    if (observers) ..._observerLayouts,
    if (nativeResources) 6: HeapLayout(6, [], weak: resourceFields),
  };
  late final code = {
    for (final f in heapServices(
      (map: _map, abort: _abort, anonymous: linux ? 32 : 4096),
      anchor: 'anchor',
      instructionBytes: unit,
      everyAllocation: false,
      remembers: true,
      layouts: classes.values,
      entries: {
        allocateBytes,
        allocateReferences,
        inArena,
        ...fixedAllocations.values,
        ...referenceAllocations.values,
        if (observers) ..._lifetimeEntries,
        if (nativeResources)
          ..._lifetimeEntries.where((e) => e != nextAttachment),
      },
    ))
      f.declaration: f,
  };
  final _memory = <int, int>{};
  final slots = <int>{}, objects = <int, int>{};
  final reads = <int>[], visited = <int>[];
  final readAt = <int>[];
  late String framePlan;
  final grants = <int>[];
  final fills = <(int, int, int)>[];
  int Function(int, int)? foreign;
  int Function(String, List<int>)? system;
  Map<String, int> constants = const {};
  void Function(Declaration, int)? observeLoad;
  void Function(int)? observeStore;
  void Function(Declaration, int)? observeLeadingZeros;
  void Function(int)? observeMark;
  void Function(int)? afterTrace;
  var _sp = frame, collections = 0;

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
    observeStore?.call(at);
    if (n == 4) observeMark?.call(at);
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

  int _read(Declaration owner, int at, AccessWidth width) {
    observeLoad?.call(owner, at);
    final value = load(at, width.bytes);
    if (at > frame && at < frame + 12288 && (at - frame) % 4096 >= 16) {
      readAt.add(at - frame);
    }
    if (slots.contains(at)) {
      reads.add(objects[value]!);
    }
    if (width == heapFormat.tagWidth && objects.containsKey(at)) {
      visited.add(objects[at]!);
    }
    return value;
  }

  int call(Declaration id, List<int> args) {
    if (id.library == 'libc' && system != null) return system!(id.name, args);
    if (id == _abort) throw _abort;
    if (id == _map) return arena;
    if (id == (library: 'libc', name: 'memset')) {
      final [address, value, bytes] = args;
      fills.add((address, value, bytes));
      for (var i = 0; i < bytes; i++) {
        _memory[address + i] = value & 255;
      }
      return address;
    }
    if (id == collectGarbage) collections++;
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
        if (op case CountZerosI64(trailing: false)) {
          observeLeadingZeros?.call(id, a.single);
        }
        values[v] = switch (op) {
          ConstI64(:final bits) => bits,
          DataAddress(:final symbol) => _symbols[symbol] ?? constants[symbol]!,
          FrameAddress() => frame,
          CopyI64() => a.single,
          LoadReference(:final offset) => _read(id, a.single + offset, .word),
          StackSpace(:final bytes) => _sp -= bytes,
          LoadWord(:final offset, :final width) => _read(
            id,
            a.single + offset,
            width,
          ),
          StoreWord(:final offset, :final width) => store(
            a.first + offset,
            a.last,
            width.bytes,
          ),
          CallDirect(:final target) => call(target, a),
          CallAddress() => foreign!(a.first, a.last),
          _ => _calculate(op, a),
        };
      }
      final end = block.end;
      if (end is Return) {
        _sp = before;
        final result = read(end.value);
        if (id == collectGarbage) afterTrace?.call(result);
        return result;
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
    final shape = classes[tag]!;
    return switch (shape.stride) {
      1 => call(allocateBytes, [tag, elements]),
      8 => call(allocateReferences, [tag, elements]),
      _ => call(allocateInitialized, [tag, shape.bytes]),
    };
  }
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
        '${machine.caller}, ${bank(caller.saved)}⟩';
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
    for (final n in [1, 4, 10, 17]) {
      for (final fault in [
        null,
        _Fault.omit,
        if (n == 17) ...[_Fault.spill, _Fault.save, _Fault.scope],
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
      budget = min(budget + 8 * live, 8 * chunk + live ~/ 16);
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
    if (hi != right - right % 16) throw StateError('Unused prefix at $hi.');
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
    2: [for (var i = 1; i <= 125; i++) i * 8],
    128: [16],
    130: [8, 16, for (var i = 0; i < 3250; i++) 2048 + i * 8],
    16383: [],
    16384: [24],
  };
  const slices = [
    [(0, 0), (126, 2), (253, 128), (254, 130), (509, 16383), (511, 16384)],
    <(int, int)>[],
    <(int, int)>[],
    [(0, 16384), (127, 0), (128, 2)],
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
    final claim = 'frame_index.accepts $width $slices $directory';
    lines.add('example : $claim $keys $results = true := by decide +kernel');
    keys[0] ^= 1;
    lines.add('example : $claim $keys $results = false := by decide +kernel');
    count += results.length;
  }
  return count;
}

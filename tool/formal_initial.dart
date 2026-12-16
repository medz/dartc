part of 'formal.dart';

/// Project the actual command and its callees. Lean sees the call operands,
/// the literal definitions preceding them and all transfers, independently
/// of the allocator decision.
void _initialCases(
  List<String> lines,
  LirFunction main,
  List<LirFunction> callees,
  int degree,
  int tag,
) {
  const symbol = 'entry';
  final owner = main.declaration;
  String code(LirFunction f) =>
      _leanBlocks(f, (op) => _grantWord(op, owner, symbol));
  final head = main.blocks.first;
  final call = head.definitions
      .map((e) => e.$2)
      .whereType<CallDirect>()
      .singleWhere((op) => op.target == allocateObject);
  final size = call.arguments.last;
  final bytes =
      (head.definitions.singleWhere((d) => d.$1 == size).$2 as ConstI64).bits;
  final label = 'initial$degree';
  lines.add('def $label : mir.Fn := ${code(main)}');

  InitialGrant check(
    bool ok, {
    LirFunction? body,
    LirFunction? extra,
    BigInt? claimed,
  }) {
    final root = body ?? main;
    final functions = [...callees, ?extra];
    final grant = InitialGrant(owner, symbol)..inspect(root);
    functions.forEach(grant.inspect);
    if (grant.bytes != (ok ? bytes : null)) {
      throw StateError(
        'Unexpected grant for $owner with ${extra?.declaration}',
      );
    }
    final entry = body == null ? label : code(body);
    lines.add(
      'example : initial.eligible $entry [${functions.map(code).join(',')}] '
      '${claimed ?? bytes} = $ok := by decide +kernel',
    );
    return grant;
  }

  final grant = check(true);
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _initialMapping(lines, grant, bytes, tag, unit, linux);
  }
  if (degree != 2) return;
  // A zero tag alone would also accept an unconditional store of zero.
  _initialMapping(lines, grant, bytes, tag + 1, 4, false);

  LirFunction change({WordOp? amount, Transfer? end}) => main.withBlocks([
    BasicBlock(head.id, head.parameters, [
      for (final (v, op) in head.definitions)
        (v, v == size ? amount ?? op : op),
    ], end ?? head.end),
    ...main.blocks.skip(1),
  ]);
  check(false, body: change(end: Jump(Edge(head.id, head.parameters))));
  for (final n in [-1, 0, 15, heapFormat.reservationBytes + 8]) {
    check(
      false,
      claimed: BigInt.from(n).toUnsigned(64),
      body: change(amount: ConstI64(n)),
    );
  }
  check(
    false,
    body: change(amount: AddI64(call.arguments.first, call.arguments.first)),
  );
  for (final f in _hazards(owner, symbol)) {
    check(false, extra: f);
  }
}

/// Run the actual page request with both possible categories of result.
/// In particular a failed call cannot touch the header.
void _initialMapping(
  List<String> lines,
  InitialGrant grant,
  int bytes,
  int tag,
  int unit,
  bool linux,
) {
  final service =
      HeapPlan(const [], everyAllocation: false, frames: FrameUses())
          .services(
            (
              map: _HeapTrace._map,
              abort: _HeapTrace._abort,
              anonymous: linux ? 32 : 4096,
            ),
            anchor: 'anchor',
            instructionBytes: unit,
            entries: {allocateObject},
            grant: grant,
          )
          .singleWhere((f) => f.declaration == allocateObject);
  for (final base in [_HeapTrace.arena, -1]) {
    final memory = _HeapTrace(unit, linux, open: false);
    memory.code[allocateObject] = service;
    final maps = <List<int>>[], writes = <(int, int)>[];
    var aborts = 0;
    memory.observeWrite = (at, n) => writes.add((at, n));
    memory.observeBytes = (_, at, n) => throw StateError('Read at $at');
    memory.system = (name, args) {
      if (name == 'mmap') {
        maps.add(args);
        return base;
      }
      if (name != 'abort') throw StateError(name);
      aborts++;
      throw _HeapTrace._abort;
    };
    int? returned;
    try {
      returned = memory.call(allocateObject, [tag, bytes]);
    } catch (e) {
      if (e != _HeapTrace._abort) rethrow;
    }
    final stores = [for (final (at, n) in writes) (at, n, memory.load(at, n))];
    final result = returned == null ? 'none' : 'some $returned';
    void observe(bool ok, int extent, int address) {
      lines.add(
        'example : initial.checks $linux $extent $tag ($address) '
        '⟨$maps,$stores,$aborts,$result⟩ = $ok := by decide +kernel',
      );
    }

    observe(true, bytes, base);
    observe(false, bytes + 8, base);
    observe(false, bytes, base + 8);
  }
}

String _grantWord(WordOp op, Declaration owner, String symbol) => switch (op) {
  ConstI64(:final bits) => '(.lit ${BigInt.from(bits).toUnsigned(64)})',
  CallDirect(target: allocateObject, :final arguments) =>
    '(.call ${_values(arguments)})',
  CallDirect(:final target, :final collects)
      when collects || {owner, rememberStore}.contains(target) =>
    '(.frame [])',
  CallAddress() => '(.frame [])',
  DataAddress(symbol: final key) when {symbol, heapState}.contains(key) =>
    '(.frame [])',
  _ => '(.other 0 [])',
};

Iterable<LirFunction> _hazards(Declaration owner, String symbol) sync* {
  for (final hazard in <WordOp Function(ValueId)>[
    (v) => CallDirect(allocateObject, [v, v]),
    (v) => CallDirect(collectGarbage, [], collects: true),
    (v) => CallDirect(rememberStore, [v, v]),
    (v) => CallDirect(owner, []),
    (v) => CallAddress(v, []),
    (v) => DataAddress(symbol),
    (v) => DataAddress(heapState),
  ]) {
    final f = WordBuilder((library: 'program', name: 'extra'));
    final b = f.block();
    b.end = Return(b.add(hazard(b.number(24))));
    yield f.finish();
  }
}

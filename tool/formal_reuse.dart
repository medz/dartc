part of 'formal.dart';

/// Start with the source constructors. Check the no-retention argument
/// on these bodies, before replacing their recursion with a chain loop.
Future<int> _borrowedChains(List<String> lines) async {
  final library = await _userMir('test/collection/links.dart');
  final entry = library.keys.singleWhere((d) => d.name == 'main');
  final leaves = LeafInliner(library);
  final src = {
    for (final b in library.values)
      if (b.declaration.library == entry.library)
        b.declaration: leaves.inline(b, maxValues: arm.maxValues ~/ 2),
  };
  final numbers = {for (final (i, d) in src.keys.indexed) d: i};
  final writes = storedParameters(src);
  final calls = (
    collecting: {
      for (final b in src.values)
        if (b.signature.returnsReference) b.declaration,
    },
    retainingNothing: {
      for (final e in writes.entries)
        if (e.value.isEmpty) e.key,
    },
    givingBack: <Declaration>{},
  );
  final bodies = {for (final b in src.values) b.declaration: b.optimize()};
  final main = bodies[entry]!;
  final inputs = CallInputs(bodies.values.toList(), [entry], closed: calls);
  final counts = {
    for (final b in library.values) b.declaration: b.parameters.length,
    for (final t in main.callees)
      if (t.name.startsWith('print<')) t: 1,
    allocateObject: 2,
  };
  final arities = inputs.arities(counts)!;
  LirFunction lower(MirFunction f) {
    verifyMir(f, .functionOptimization, counts);
    final lowered = f.lower(inputs: inputs, heapCalls: calls);
    verifyLir(lowered, arities);
    return lowered;
  }

  final code = lower(main);
  final sites = _borrowedSites(lines, main, calls, bodies, src, numbers, lower);
  String prefix(MirFunction owner, String name) {
    final text = _regionFn(owner, numbers);
    final program = [
      for (final MapEntry(key: id, value: body) in src.entries)
        '(${numbers[id]}, ${id == entry ? text : _regionFn(body, numbers)})',
    ];
    lines.add('def $name : regions.Program := $program');
    final stored = [
      for (final e in writes.entries) '(${numbers[e.key]},${e.value.toList()})',
    ];
    final retained = [for (final d in calls.retainingNothing) numbers[d]];
    return 'reuse.accepts $name $stored $retained ${numbers[entry]} '
        '${text.substring(1, text.length - 1)} $sites';
  }

  final lateUse = _lateUse(main, calls, bodies, counts);
  _checkBorrowing(
    lines,
    prefix(main, 'chainsSource'),
    prefix(lateUse, 'chainsAlias'),
    code,
    calls.collecting,
    numbers,
  );
  return sites.length;
}

/// Observe each word written, including the head that the builder returns.
/// Poison the destination so a missing write cannot read back a fresh zero.
void _borrowedImage(
  List<String> lines,
  String name,
  MirFunction src,
  MirFunction loop,
  LirFunction lowered,
  int n,
  int words,
) {
  final id = src.declaration;
  final base = n == 0 ? 0 : _HeapTrace.arena;
  final m = _HeapTrace(4, false, open: false);
  m.code[id] = lowered;
  for (var i = 0; i < n * words; i++) {
    m.store(base + i * 8, -1);
  }
  final stores = <int>[];
  m.observeWrite = (at, bytes) {
    if (bytes != 8) throw StateError('Partial chain store');
    stores.add(at);
  };
  m.beforeCall = (t) => throw StateError('Call inside builder: $t');
  final result = m.call(id, [n, base]);
  final image = [
    for (var i = 0; i < n; i++)
      [for (var j = 0; j < words; j++) m.load(base + 8 * (i * words + j))],
  ];
  String op(MirOp o) => _chainOp(o, id);
  lines.add(
    'def ${name}Image := reuse.builds ${_leanBlocks(src, op)} '
    '${_leanBlocks(loop, op)} $name $base',
  );
  // Name the pieces separately so elaboration never nests a whole chain.
  void pieces(String label, String type, List<Object> all) {
    final parts = <String>[];
    for (var i = 0; i < all.length; i += 64) {
      final part = '$label$i';
      final rows = all.sublist(i, min(i + 64, all.length));
      lines.add('def $part : $type := $rows');
      parts.add(part);
    }
    lines.add('def $label : List ($type) := $parts');
  }

  pieces('${name}Stores', 'List Nat', stores);
  pieces('${name}Words', 'List (List Nat)', image);
  void see(int head, bool ok) => lines.add(
    'example : ${name}Image $head ${name}Stores ${name}Words = $ok := by decide +kernel',
  );
  see(result, true);
  if (n > 1) see(base, false);
}

void _checkBorrowing(
  List<String> lines,
  String prefix,
  String alias,
  LirFunction f,
  Set<Declaration> builders,
  Map<Declaration, int> numbers,
) {
  final defs = f.blocks.single.definitions;
  final (v, call) = defs.singleWhere(
    (d) => d.$2 is CallDirect && (d.$2 as CallDirect).target == allocateObject,
  );
  final size = (call as CallDirect).arguments.last;
  final amount = defs.singleWhere((d) => d.$1 == size).$2 as ConstI64;
  final bytes = amount.bits;
  String encode(WordOp op) => switch (op) {
    ConstI64(:final bits) => '(.lit $bits)',
    CallDirect(target: allocateObject, collects: true, :final arguments) =>
      '(.other 0 ${_values(arguments)})',
    CallDirect(collects: false, :final target, :final arguments)
        when builders.contains(target) =>
      '(.call ${[numbers[target], ...arguments.map((v) => v.index)]})',
    CallDirect(collects: false, :final arguments) =>
      '(.other 1 ${_values(arguments)})',
    _ => '(.frame [])',
  };
  void see(bool ok, {WordOp? old, WordOp? by, int? extent, String? input}) {
    final text = _leanBlocks(f, (op) => encode(identical(op, old) ? by! : op));
    lines.add(
      'example : ${input ?? prefix} $text ${v.index} ${extent ?? bytes} = $ok := by decide +kernel',
    );
  }

  see(true);
  see(false, input: alias);
  // Move the proposed bound and the emitted request together.
  see(false, old: amount, by: ConstI64(bytes - 8), extent: bytes - 8);
  final last = defs
      .map((d) => d.$2)
      .whereType<CallDirect>()
      .lastWhere((c) => builders.contains(c.target));
  see(
    false,
    old: last,
    by: CallDirect(last.target, [
      last.arguments.first,
      size,
    ], signature: last.signature),
  );
  see(
    false,
    old: last,
    by: CallDirect(
      last.target,
      last.arguments,
      signature: last.signature,
      collects: true,
    ),
  );
}

List<String> _borrowedSites(
  List<String> lines,
  MirFunction main,
  HeapCalls calls,
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, MirFunction> src,
  Map<Declaration, int> numbers,
  LirFunction Function(MirFunction) lower,
) {
  final uses = main.regions(calls).values.single;
  final sites = <String>[];
  final block = main.blocks.single;
  for (final (i, (v, op)) in block.definitions.indexed) {
    if (op is! StaticCall || !calls.collecting.contains(op.target)) continue;
    final dst = op.target;
    final builder = bodies[dst]!;
    final arg = op.arguments.single;
    final n =
        (block.definitions.singleWhere((d) => d.$1 == arg).$2 as IntLiteral)
            .value;
    final NewChain(:classTag, :link, :values) =
        builder.blocks.single.definitions.single.$2 as NewChain;
    final fields = [for (final x in values) x == null ? 0 : x + 1];
    final name = 'chainUse$i';
    lines.add(
      'def $name : reuse.Site := ⟨$i,${uses[i]},${numbers[dst]},'
      '${v.index},${arg.index},$n,⟨$classTag,$link,$fields⟩⟩',
    );
    sites.add(name);
    _borrowedImage(
      lines,
      name,
      src[dst]!,
      builder,
      lower(builder),
      n,
      values.length + 1,
    );
  }

  return sites;
}

/// Read an earlier chain again after the last construction. Reject this
/// both through lowering and with the original region ends in Lean.
MirFunction _lateUse(
  MirFunction f,
  HeapCalls calls,
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, int> arities,
) {
  final b = f.blocks.single;
  final consumers = [
    for (final (_, op) in b.definitions)
      if (op is StaticCall &&
          calls.retainingNothing.contains(op.target) &&
          !op.signature.returnsReference)
        op,
  ];
  final later = f.withBlocks([
    BasicBlock(b.id, b.parameters, [
      ...b.definitions,
      (ValueId(f.valueLimit), consumers[1]),
    ], b.end),
  ]);
  verifyMir(later, .functionOptimization, arities);
  final inputs = CallInputs({...bodies, f.declaration: later}.values.toList(), [
    f.declaration,
  ], closed: calls);
  final actual = inputs.arities(arities)!;
  if (calls.collecting.any((t) => actual[t] != arities[t])) {
    throw StateError('A later read still needs the original chain.');
  }
  return later;
}

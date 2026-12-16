part of 'formal.dart';

/// The index is the only parameter. The step writes the recursive call's
/// result into one reference field and writes scalars everywhere else.
MirFunction _building(int tag, int link, List<int> fields) {
  const signature = CallSignature(returnsReference: true);
  ValueId v(int i) => ValueId(i);
  final scalars = [v(0), v(1), v(4)];
  return MirFunction(_self, signature: signature, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [(v(1), IntLiteral(0)), (v(2), WordEquals(v(0), v(1)))],
      Branch(v(2), Edge(BlockId(1)), Edge(BlockId(2))),
    ),
    BasicBlock(BlockId(1), [], [(v(3), NullLiteral())], Return(v(3))),
    BasicBlock(BlockId(2), [], [
      (v(4), IntLiteral(1)),
      (v(5), IntSubtract(v(0), v(4))),
      (v(6), StaticCall(_self, [v(5)], signature: signature)),
      (v(7), NewInstance(tag, fields.length, storage: .heap)),
      for (final (i, selector) in fields.indexed)
        (
          v(8 + i),
          WriteField(
            v(7),
            i,
            i == link ? v(6) : scalars[selector],
            reference: i == link,
          ),
        ),
    ], Return(v(7))),
  ]);
}

String _chainOp(MirOp op, Declaration self) => switch (op) {
  IntLiteral(:final value) => '(.lit $value)',
  WordEquals(:final left, :final right) =>
    '(.other 0 [${left.index}, ${right.index}])',
  IntSubtract(:final left, :final right) =>
    '(.other 1 [${left.index}, ${right.index}])',
  NullLiteral() => '(.other 5 [])',
  StaticCall(
    :final target,
    :final arguments,
    signature: CallSignature(returnsReference: true),
  )
      when target == self =>
    '(.call ${_values(arguments)})',
  NewInstance(:final classTag, :final fields, storage: .heap) =>
    '(.other 2 [$classTag, $fields])',
  WriteField(:final receiver, :final field, :final value, :final reference) =>
    reference
        ? '(.write ${receiver.index} $field ${value.index})'
        : '(.other 3 [${receiver.index}, $field, ${value.index}])',
  NewChain(:final length, :final classTag, :final link, :final values) =>
    '(.other 4 ${[length.index, classTag, link, for (final v in values) v == null ? 0 : v + 1]})',
  _ => throw StateError('Unexpected construction $op'),
};

Future<int> _chains(List<String> lines) async {
  final random = Random(285);
  var checked = 0;
  for (final width in [1, 2, 3, 4, 7]) {
    for (final link in {0, width - 1}) {
      final tag = 1 + random.nextInt(100);
      final fields = [
        for (var i = 0; i < width; i++) i == link ? 1 : random.nextInt(3),
      ];
      checked += _checkChain(lines, _building(tag, link, fields));
    }
  }
  for (final (name, entries) in [
    ('links', ['chain', 'padded']),
    ('objects', ['build']),
  ]) {
    final library = await _userMir('test/collection/$name.dart');
    if (name == 'links') {
      _checkJoins(
        lines,
        library.values.singleWhere(
          (f) => f.declaration.name.startsWith('check<'),
        ),
      );
    }
    final leaves = LeafInliner(library);
    for (final entry in entries) {
      final body = library.values.singleWhere(
        (f) => f.declaration.name == entry,
      );
      final expanded = leaves.inline(body, maxValues: arm.maxValues ~/ 2);
      checked += _checkChain(lines, expanded);
    }
  }
  return checked;
}

/// Check the source of the recursive result, including both conditional
/// joins. A store on that path must keep the call from becoming a tail call.
void _checkJoins(List<String> lines, MirFunction body) {
  final self = body.declaration;
  final signatures = {self: body.parameters.length};
  String encode(MirOp op) => switch (op) {
    ReadField(:final receiver, :final field, reference: true) =>
      '(.other 64 [${receiver.index}, $field])',
    _ => _parallelOp(op, self),
  };
  final site = body.blocks.singleWhere(
    (b) => b.definitions.lastOrNull?.$2 is StaticCall,
  );
  final result = site.definitions.last.$1;
  final Jump(:edge) = site.end as Jump;
  final shortened = body.shortcutTransfers();
  verifyMir(shortened, .functionOptimization, signatures);
  final before = _leanBlocks(body, encode);
  final after = _leanBlocks(shortened, encode);

  void check(String f, String g, bool expected) {
    lines.add(
      'example : tails.shortcut $f $g ${site.id.index} = $expected := '
      'by decide +kernel',
    );
  }

  check(before, after, true);
  final (loop, back, step) = _checkBackEdge(
    lines,
    body,
    site.id,
    encode,
    shortened,
    signatures,
  );
  _checkTraversal(lines, loop, back, step);

  check(
    before,
    after.replaceFirst(
      '(.ret ${result.index})',
      '(.ret ${body.parameters.last.index})',
    ),
    false,
  );
  final withStore = body.withBlocks([
    for (final b in body.blocks)
      if (b.id == edge.block)
        BasicBlock(b.id, b.parameters, [
          (
            ValueId(body.valueLimit),
            WriteField(body.parameters.first, 1, b.parameters.single),
          ),
        ], b.end)
      else
        b,
  ]);
  verifyMir(withStore, .frontend, signatures);
  final kept = withStore.optimize();
  verifyMir(kept, .functionOptimization, signatures);
  if (kept.blocks.singleWhere((b) => b.id == site.id).end is! Jump) {
    throw StateError('Dropped a write after a recursive call');
  }
  check(_leanBlocks(withStore, encode), after, false);
}

/// An owner survives each effectful call. Preserve the call itself,
/// its arguments and the owner on the loop edge.
Future<void> _ownerLoop(List<String> lines) async {
  final library = await _userMir('test/collection/anchors.dart');
  final f = library.values.singleWhere(
    (f) => f.declaration.name.startsWith('repeat<'),
  );
  final site = f.blocks.singleWhere(
    (b) => b.definitions.any((d) => d.$2 is StaticCall),
  );
  final operation = site.definitions
      .map((d) => d.$2)
      .whereType<StaticCall>()
      .singleWhere((op) => op.target != f.declaration);
  String encode(MirOp op) {
    if (!identical(op, operation)) return _parallelOp(op, f.declaration);
    final args = _values(mirInputs(op));
    return operation.signature.recordResult == 0
        ? '(.other 100 $args)'
        : '(.frame $args)';
  }

  final (
    _,
    back,
    _,
  ) = _checkBackEdge(lines, f, site.id, encode, f.shortcutTransfers(), {
    for (final body in library.values) body.declaration: body.parameters.length,
  });
  if (back.definitions.where((d) => d.$2 is StaticCall).length != 1) {
    throw StateError('Expected one resource operation per iteration.');
  }
}

/// Assign identity numbers by walking the original definitions. Read the
/// proposed keys and values separately, including their iteration order.
void _checkIndex<T extends Object>(
  List<String> lines,
  List<(int, T)> source,
  List<(int, T)> table, {
  bool swap = false,
}) {
  final ids = Map<T, int>.identity();
  for (final (i, (_, value)) in source.indexed) {
    ids[value] = i;
  }
  List<(int, int)> encode(List<(int, T)> items) => [
    for (final (k, v) in items) (k, ids[v]!),
  ];
  final original = encode(source), observed = encode(table);
  void check(bool ok) => lines.add(
    'example : mir.indexMatches $original $observed = $ok := by decide +kernel',
  );
  check(true);
  if (swap) {
    final (a, x) = observed.first;
    final (b, y) = observed.last;
    observed.first = (a, y);
    observed.last = (b, x);
    check(false);
  }
}

(MirFunction, BasicBlock<MirOp>, Edge) _checkBackEdge(
  List<String> lines,
  MirFunction body,
  BlockId site,
  String Function(MirOp) encode,
  MirFunction shortened,
  Map<Declaration, int> signatures,
) {
  final self = body.declaration;
  final after = _leanBlocks(shortened, encode);
  final loop = body.optimize();
  verifyMir(loop, .functionOptimization, signatures);
  final back = loop.blocks.singleWhere((b) => b.id == site);
  final entry = shortened.blocks.first;
  final Jump(edge: backEdge) = back.end as Jump;
  _checkMirIndices(lines, shortened, encode);
  _checkMirIndices(lines, loop, encode);
  void accepts(MirFunction f, bool expected) => lines.add(
    'example : walks.accepts ${shortened.valueLimit} $after '
    '${_leanBlocks(f, encode)} = $expected := by decide +kernel',
  );
  accepts(loop, true);
  for (final edge in [
    Edge(entry.id, backEdge.arguments.reversed),
    Edge(site, backEdge.arguments),
  ]) {
    accepts(
      loop.withBlocks([
        for (final b in loop.blocks)
          if (b == back)
            BasicBlock(b.id, b.parameters, b.definitions, Jump(edge))
          else
            b,
      ]),
      false,
    );
  }
  if (back.definitions.any((d) => d.$2 is StaticCall)) {
    accepts(
      loop.withBlocks([
        for (final b in loop.blocks)
          if (b == back)
            BasicBlock(
              b.id,
              b.parameters,
              b.definitions.where((d) => d.$2 is! StaticCall),
              b.end,
            )
          else
            b,
      ]),
      false,
    );
  }
  final digits = ValueId(body.valueLimit);
  final withFrame = body.withBlocks([
    for (final b in body.blocks)
      if (b == body.blocks.first)
        BasicBlock(b.id, b.parameters, [
          (digits, IntToString(body.parameters.last)),
          (ValueId(body.valueLimit + 1), StaticCall(consoleLine, [digits])),
          ...b.definitions,
        ], b.end)
      else
        b,
  ]);
  verifyMir(withFrame, .frontend, {...signatures, consoleLine: 1});
  final kept = withFrame.optimize();
  verifyMir(kept, .functionOptimization, {...signatures, consoleLine: 1});
  if (!kept.callees.contains(self)) {
    throw StateError('The loop reuses storage in its own frame.');
  }
  return (loop, back, backEdge);
}

int _checkChain(List<String> lines, MirFunction body) {
  final self = body.declaration;
  final signatures = {self: 1, allocateObject: 2};
  final loop = body.optimize();
  verifyMir(body, .libraryOptimization, signatures);
  verifyMir(loop, .functionOptimization, signatures);
  final NewChain(:classTag, :link, :values) =
      loop.blocks.single.definitions.single.$2 as NewChain;
  final width = values.length;
  final fields = [for (final value in values) value == null ? 0 : value + 1];
  String op(MirOp op) => _chainOp(op, self);
  final checker =
      'chains.accepts ${_leanBlocks(body, op)} '
      '${_leanBlocks(loop, op)} ⟨$classTag, $link, $fields⟩ '
      '${_HeapTrace.arena}';
  var checked = 0;
  for (final (single, known) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    for (final n in known ? [5, 8] : [0, 1, 2, 5, 8]) {
      final code = loop.lower(
        everyAllocation: single,
        inputs: known ? _chainSource(loop, n) : null,
      );
      verifyLir(code, signatures);
      final m = _HeapTrace(4, false)..grants.clear();
      m.code[self] = code;
      final bytes = 8 * (width + 1);
      // A grant can still hold data from the previous collection.
      for (var i = 0; i < n * bytes; i += 8) {
        m.store(_HeapTrace.arena + i, -1);
      }
      final result = m.call(self, [n]);
      final rows = [
        for (var i = n - 1; i >= 0; i--)
          for (final at in [_HeapTrace.arena + i * bytes])
            [for (var j = 0; j < bytes; j += 8) m.load(at + j)],
      ];
      final sizes = single ? List.filled(n, 1) : [if (n > 0) n];
      lines.add(
        'example : $checker $n $sizes ⟨${m.grants}, $result, $rows⟩ '
        '= true := by decide +kernel',
      );
      if (!single && n == 5) {
        rows.first[link + 1] = 0;
        lines.add(
          'example : $checker $n $sizes ⟨${m.grants}, $result, $rows⟩ '
          '= false := by decide +kernel',
        );
      }
      checked++;
    }
  }
  return checked;
}

/// Compare ordinary field loads with the generated guard, both transfers
/// and the cold block. No contiguity premise goes into the checker.
String _walkOp(Object op) => switch (op) {
  ReadField(:final receiver, :final field, :final reference) =>
    '(.other ${reference ? 2 : 1} [${receiver.index}, ${8 + 8 * field}])',
  LoadReference(:final address, :final offset) =>
    '(.other 2 [${address.index}, $offset])',
  LoadWord(:final address, :final offset, width: .word) =>
    '(.other 1 [${address.index}, $offset])',
  IntAdd(:final left, :final right) ||
  AddI64(:final left, :final right) => '(.add ${left.index} ${right.index})',
  IntLiteral(value: final bits) || ConstI64(:final bits) => '(.lit ($bits))',
  IntSubtract(:final left, :final right) || SubI64(:final left, :final right) =>
    '(.other 3 [${left.index}, ${right.index}])',
  WordEquals(:final left, :final right) ||
  EqualI64(
    :final left,
    :final right,
  ) => '(.other 0 [${left.index}, ${right.index}])',
  _ => throw StateError('Unexpected walk operation $op'),
};

// Expand the null test independently. The lowering must preserve the
// value check and use the loaded link whenever the prediction fails.
void _checkTraversal(
  List<String> lines,
  MirFunction loop,
  BasicBlock<MirOp> back,
  Edge edge,
) {
  final zero = ValueId(loop.valueLimit);
  final original = loop.withBlocks([
    for (final b in loop.blocks)
      BasicBlock(b.id, b.parameters, [
        for (final (id, op) in b.definitions)
          if (op is IsNull) ...[
            (zero, IntLiteral(0)),
            (id, WordEquals(op.value, zero)),
          ] else
            (id, op),
      ], b.end),
  ]);
  final code = loop.lower();
  verifyLir(code, {loop.declaration: 2});
  final base = _leanBlocks(original, _walkOp);
  final miss = loop.blocks.map((b) => b.id.index).reduce(max) + 1;
  final seen = edge.arguments.first.index, guess = zero.index + 2;
  final receiver = loop.blocks[1].parameters.first.index;
  final fast = [guess, edge.arguments.last.index];
  final slow = [seen, edge.arguments.last.index];
  void check(int offset, bool expected) => lines.add(
    'example : chains.guardShape $base ${_leanBlocks(code, _walkOp)} '
    '${back.id.index} $receiver $miss ($offset) $seen $guess $fast $slow = $expected := by decide +kernel',
  );
  check(-24, true);
  check(-16, false);
}

int _checkWalks(List<String> lines) {
  var checked = 0;
  ValueId v(int i) => ValueId(i);
  BlockId b(int i) => BlockId(i);
  for (final (link, data) in [(0, 1), (1, 0), (2, 5), (7, 2)]) {
    final loop = MirFunction(
      _self,
      signature: const CallSignature(references: {0}),
      [
        BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1), [v(0), v(1)]))),
        BasicBlock(
          b(1),
          [v(2), v(3)],
          [],
          Branch(v(2), Edge(b(2)), Edge(b(3))),
        ),
        BasicBlock(b(2), [], [
          (v(4), ReadField(v(2), data)),
          (v(5), ReadField(v(2), link, reference: true)),
          (v(6), IntAdd(v(3), v(4))),
        ], Jump(Edge(b(1), [v(5), v(6)]))),
        BasicBlock(b(3), [], [], Return(v(3))),
      ],
    );
    verifyMir(loop, .functionOptimization, {_self: 2});
    final code = loop.lower();
    verifyLir(code, {_self: 2});
    final base = _leanBlocks(loop, _walkOp);
    final delta = -(16 + 8 * max(link, data));
    void check(LirFunction f, List<int> fast, bool ok) => lines.add(
      'example : chains.guardShape $base ${_leanBlocks(f, _walkOp)} 2 2 4 ($delta) '
      '5 8 $fast [5,6] = $ok := by decide +kernel',
    );
    check(code, [8, 6], true);
    final blocks = [...code.blocks];
    final step = blocks[2], slow = blocks[3];
    final branch = step.end as Branch;
    blocks[2] = BasicBlock(
      step.id,
      step.parameters,
      step.definitions,
      Branch(branch.condition, Edge(b(1), [v(8), v(4)]), branch.no),
    );
    check(code.withBlocks(blocks), [8, 4], false);
    blocks[2] = step;
    blocks[3] = BasicBlock(slow.id, [], [], Jump(branch.yes));
    check(code.withBlocks(blocks), [8, 6], false);
    checked++;
  }
  return checked;
}

void _checkMirIndices(
  List<String> lines,
  MirFunction f,
  String Function(MirOp) encode,
) {
  // Shortcuts leave gaps. The new entry puts the highest parameter IDs
  // first, ahead of the original definitions.

  final graph = _leanBlocks(f, encode);
  _checkIndex(
    lines,
    [for (final b in f.blocks) (b.id.index, b)],
    [for (final e in f.indexBlocks().entries) (e.key.index, e.value)],
  );
  _checkIndex(
    lines,
    [
      for (final b in f.blocks)
        for (final (id, op) in b.definitions) (id.index, op),
    ],
    [for (final e in f.indexDefinitions().entries) (e.key.index, e.value)],
  );
  final b = f.blockLimit, v = f.valueLimit;
  for (final (blocks, values, ok) in [
    (b, v, true),
    (b + 1, v, false),
    (b, v - 1, false),
  ]) {
    lines.add(
      'example : mir.limits $graph $blocks $values = $ok := by decide +kernel',
    );
  }
}

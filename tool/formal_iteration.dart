part of 'formal.dart';

/// Resolve just the user libraries. No library body from the SDK is loaded
/// into MIR. Observe the binding of ordinary callbacks and record projections
/// at the actual call, including the context argument.
Future<void> _checkIteration() async {
  final out = StringBuffer(
    'import dartc.optimize.multiples\n'
    'import dartc.optimize.scopes\n'
    'import dartc.optimize.products\n'
    'import dartc.optimize.voidExits\nimport dartc.runtime.batches\nimport dartc.runtime.lines\nimport dartc.runtime.text\nimport dartc.optimize.leaf\nimport dartc.optimize.scalars\n'
    'import dartc.optimize.affine\nimport dartc.optimize.pruning\nimport dartc.optimize.bytes\nimport dartc.optimize.bounds\nimport dartc.optimize.scans\nimport dartc.optimize.strides\nimport dartc.optimize.counts\nimport dartc.lowering.packed\nopen mir\n',
  );
  for (final name in ['sum', 'record_sum']) {
    final bodies = await _userMir('bench/programs/$name.dart');
    _callbackSite(out, bodies);
  }
  final loops = await _userMir('test/parallel/loops.dart');
  await _scopedCalls(out);
  _affineCases(out);
  await _checkBytes(out);
  await _checkText(out);
  _lineCalls(out);
  await _checkBatches(out);
  _rewrote(_lineWrites(out), 'decimal console lines');
  _iterationWorker(
    out,
    loops.values.singleWhere((f) => f.declaration.name == 'fold'),
  );
  _bind('Iteration', '$out');
}

final _analysis = AnalysisContextCollection(
  includedPaths: [
    for (final path in ['test', 'bench']) Directory(path).absolute.path,
  ],
);

Future<T> _withEntry<T>(
  String source,
  T Function(List<CompilationUnit>, TopLevelFunctionElement) use,
) async {
  final path = File(source).absolute.path;
  final temporary = source.startsWith('test/') || source.startsWith('bench/')
      ? null
      : AnalysisContextCollection(includedPaths: [path]);
  final analysis = temporary ?? _analysis;
  try {
    final resolver = LibraryResolver(analysis.contextFor(path).currentSession);
    final libraries = (await resolver.resolve(path))!;
    final entry = libraries.first.element.topLevelFunctions.singleWhere(
      (f) => f.name == 'main',
    );
    final units = [
      for (final library in libraries)
        for (final unit in library.units) unit.unit,
    ];
    return use(units, entry);
  } finally {
    await temporary?.dispose();
  }
}

Future<Map<Declaration, MirFunction>> _userMir(String source) => _withEntry(
  source,
  (units, entry) {
    final functions = LibraryMir(units, entry: entry).command();
    final result = {for (final f in functions) f.declaration: f};
    for (final f in functions) {
      verifyMir(f, .frontend, {
        ...libraryServices,
        for (final body in functions) body.declaration: body.parameters.length,
      }, structured: true);
    }
    return result;
  },
);

/// Compare the scalar subexpression consumed by the next AND, using
/// the same free variables on both sides. Read the user closure before
/// local optimization, so dropping or swapping a projection is visible.
void _callbackSite(StringBuffer out, Map<Declaration, MirFunction> bodies) {
  final entry = bodies.values.firstWhere((f) => f.declaration.name == 'main');
  final loop = bodies[entry.callees.single]!;
  final step = loop.blocks.singleWhere(
    (b) => b.end is Jump && (b.end as Jump).edge.block.index < b.id.index,
  );
  final pos = step.definitions.indexWhere((d) => d.$2 is StaticCall);
  final StaticCall(:target, :arguments) =
      step.definitions[pos].$2 as StaticCall;
  _emptyContext(out, entry, loop, bodies[target]!, arguments.first);
  final expanded = LeafInliner(bodies)
      .inline(loop, maxValues: loop.valueLimit + bodies[target]!.valueLimit);
  final after = expanded.blocks.singleWhere((b) => b.id == step.id);
  _checkAffine(out, expanded, after, 31, source: true);
  String expression(BasicBlock<MirOp> block) {
    final end = block.definitions.indexWhere((d) => d.$2 is IntAnd, pos);
    final uses = block.definitions[end].$2 as IntAnd;
    final defs = block.definitions.sublist(pos, end);
    final slice = MirFunction(loop.declaration, [
      BasicBlock(
        block.id,
        arguments.toSet().toList(),
        defs.where((d) => d.$1 != uses.right).toList(),
        Return(uses.left),
      ),
    ]);
    return _leafMir(slice, call: target);
  }

  final callee = _leafMir(bodies[target]!);
  final actual = expression(after);
  final before = expression(step);
  out.writeln(
    'example : leaf.accepts $callee $before $actual = true := by decide +kernel',
  );
  final wrong = actual.replaceFirst(
    '(.ret ${(after.definitions.firstWhere((d) => d.$2 is IntAdd)).$1.index})',
    '(.ret ${arguments.last.index})',
  );
  out.writeln(
    'example : leaf.accepts $callee $before $wrong = false := by decide +kernel',
  );
}

void _iterationWorker(StringBuffer out, MirFunction body) {
  final f = body.optimize();
  final work = scalarWork(
    [f],
    scalars: {f.declaration},
    frameBytes: _frame,
  )[f.declaration]!;
  final [entry, header, step, _] = f.blocks;
  final code = _leanBlocks(f, (op) => _parallelOp(op, f.declaration));
  final condition = (header.end as Branch).condition;
  final op =
      header.definitions.singleWhere((d) => d.$1 == condition).$2 as IntLess;
  final index = header.parameters.indexOf(op.left);
  final limit = entry.parameters[work.counter!];
  final loop = '(some ⟨${header.id.index}, ${step.id.index}, $index⟩)';
  void check(String mir, bool valid) {
    final fact = '⟨0, ${_frame(f)}, ${work.stackBytes}, $mir, $loop, []⟩';
    out.writeln(
      'example : scalars.accepts [$fact] = $valid := by decide +kernel',
    );
  }

  if (limit != op.right) {
    throw StateError('The worker cost uses the wrong bound.');
  }
  check(code, true);
  check(code.replaceFirst('(.lit (1))', '(.lit (0))'), false);
  check(
    code.replaceFirst(
      '(.other 0 [${op.left.index}, ${op.right.index}])',
      '(.other 0 [${op.right.index}, ${op.left.index}])',
    ),
    false,
  );
}

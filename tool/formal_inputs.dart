part of 'formal.dart';

Map<Declaration, MirFunction> _byDeclaration(Iterable<MirFunction> bodies) => {
  for (final f in bodies) f.declaration: f,
};

/// Give the generated recursive examples a known caller too, checking
/// all the field loads from both even and odd batch sizes on dirty memory.
CallInputs _chainSource(MirFunction loop, int n) {
  final count = ValueId(0), result = ValueId(1);
  final caller = MirFunction(_outside, signature: loop.signature, [
    BasicBlock(BlockId(0), [], [
      (count, IntLiteral(n)),
      (
        result,
        StaticCall(loop.declaration, [count], signature: loop.signature),
      ),
    ], Return(result)),
  ]);
  verifyMir(caller, .functionOptimization, {_outside: 0, loop.declaration: 1});
  return CallInputs(_byDeclaration([caller, loop]), [_outside]);
}

/// Encode the original incoming arguments, never the incoming-edge index
/// the compiler builds. Opaque producers may return every machine word.
String _inputProgram(List<MirFunction> bodies, Map<Declaration, int> ids) {
  int index(Declaration d) => ids[d] ?? bodies.length;
  String show(MirOp op) => switch (op) {
    IntLiteral(:final value) => '(.lit ($value))',
    StaticCall(:final target, :final arguments) =>
      '(.other 0 ${[index(target), ...arguments.map((v) => v.index)]})',
    FunctionReference(:final target) => '(.other 1 [${index(target)}])',
    NewChain(:final length, :final values) =>
      '(.other 2 [${length.index}, ${values.length}])',
    _ => '(.other 3 ${_values(mirInputs(op))})',
  };
  return '[${bodies.map((body) => _leanBlocks(body, show)).join(', ')}]';
}

Future<int> _chainInputs(List<String> lines) async {
  var count = 0;
  for (final (path, builder, lengths) in [
    ('bench/programs/lists.dart', 'build', [1000]),
    ('bench/programs/kept.dart', 'build', [40]),
    ('test/collection/links.dart', 'padded', [2049]),
    ('test/collection/links.dart', 'chain', [0, 2733]),
    ('test/collection/objects.dart', 'build', [1, 4, 2000, 4000]),
  ]) {
    final library = await _userMir(path);
    final entry = library.keys.singleWhere((d) => d.name == 'main');
    final leaves = LeafInliner(library);
    final bodies = [
      for (final body in library.values)
        if (body.declaration.library == entry.library)
          leaves.inline(body, maxValues: arm.maxValues ~/ 2).optimize(),
    ];
    final ids = {for (final (i, b) in bodies.indexed) b.declaration: i};
    final inputs = CallInputs(_byDeclaration(bodies), [entry]);
    _checkIndex(lines, bodies.indexed.toList(), [
      for (final e in ids.entries) (e.value, inputs[e.key]!),
    ], swap: count == 0);
    final f = bodies.singleWhere((b) => b.declaration.name == builder);
    final owner = f.declaration;
    final op = f.blocks.single.definitions.single.$2 as NewChain;
    final actual = inputs.length(owner, op.length)!;
    final expected = lengths.last;
    String key(Declaration d, ValueId v) => '(${ids[d]}, ${v.index})';
    final root = ids[entry]!, which = key(owner, op.length);
    final seen = [for (final (d, v) in actual.sources) key(d, v)];
    final program = 'callers$count';
    lines.add(
      'private def $program : List mir.Fn := ${_inputProgram(bodies, ids)}',
    );
    void check(
      List<int> roots,
      List<String> sources,
      int n,
      bool ok, {
      bool? fixed,
    }) => lines.add(
      'example : inputs.verifies $program $roots $which $sources $n '
      '${fixed ?? actual.fixed} = $ok := by decide +kernel',
    );
    check([root], seen, actual.maximum, true);
    check([root], seen, expected + 1, false);
    check([root, ids[owner]!], seen, expected, false);
    check([root], seen.sublist(0, seen.length - 1), expected, false);
    if (lengths.length > 1) check([root], seen, expected, false, fixed: true);
    if (actual.maximum != expected || actual.fixed != (lengths.length == 1)) {
      throw StateError('Changed input in $path');
    }
    final external = CallInputs(_byDeclaration(bodies), [entry, owner]);
    if (external.length(owner, op.length) != null) {
      throw StateError('External call to ${owner.name} can supply any value');
    }
    for (final n in lengths) {
      _chainGrant(lines, f, inputs, n, op, whole: true);
    }
    if (builder == 'padded') {
      // The very same call through an external entry still has to
      // preserve the tail at the boundary of the first growth unit.
      _chainGrant(lines, f, external, expected, op, whole: false);
      const over = 8 * 65536 ~/ 32 + 1;
      _chainGrant(lines, f, _chainSource(f, over), over, op, whole: false);
    }
    count++;
  }
  return count;
}

/// Read the actual grant sequence, then check the root at the machine
/// call site. Crossing a grant keeps the partial chain live.
void _chainGrant(
  List<String> lines,
  MirFunction f,
  CallInputs inputs,
  int n,
  NewChain op, {
  required bool whole,
}) {
  final code = f.lower(inputs: inputs);
  verifyLir(code, {f.declaration: 1, allocateObject: 2});
  final width = (op.values.length + 1) * 8, link = (op.link + 1) * 8;
  // Start with enough committed room for every grant. Rewinding a grant
  // during a collection is not an allocation by the chain builder.
  final m = _HeapTrace(4, false, frames: FrameUses())
    .._array(max(2 * 65536, n * width))
    ..call(collectGarbage, [])
    ..grants.clear();
  m.code[f.declaration] = code;
  final head = m.call(f.declaration, [n]);
  if (n == 0) {
    if (head != 0 || m.grants.isNotEmpty) {
      throw StateError('Unexpected storage for the empty chain.');
    }
    return;
  }
  final pair = width % 16 != 0 && n.isEven;
  lines.add(
    'example : inputs.fits $n $width $pair ${m.grants} = $whole := by decide +kernel',
  );
  lines.add(
    'example : inputs.conserves $n $width ${m.grants} = true := by decide +kernel',
  );
  for (final target in Target.values) {
    String name(Declaration d) => d.name;
    final text = TextSection.assemble([
      target == Target.linuxX64
          ? compileFunction(code, 'build', name)
          : arm.compileFunction(code, 'build', name),
    ]);
    final pc =
        text.relocations
            .singleWhere(
              (r) => r.kind.isCall && r.symbol == name(allocateObject),
            )
            .offset +
        4;
    final point = text.safepoints.singleWhere((p) => p.offset == pc);
    final a64 = target != Target.linuxX64;
    final resume = whole
        ? const <List<int>>[]
        : _chainResume(text.bytes, a64, pc);
    void verify(List<int> regs, bool ok) => lines.add(
      'example : inputs.keepsTail ${m.grants} $link $a64 $resume $regs ${point.slots} = $ok := by decide +kernel',
    );
    verify(point.registers, true);
    if (whole) {
      verify([0], false);
    } else {
      verify([], false);
      verify([point.registers.single ^ 1], false);
    }
  }
}

/// The cold call returns to an unconditional transfer. Follow that
/// displacement and submit the fill loop up to its conditional branch.
List<List<int>> _chainResume(Uint8List bytes, bool arm64, int pc) {
  final view = ByteData.sublistView(bytes);
  int word(int at) => view.getUint32(at, .little);
  final int first;
  if (arm64) {
    if (word(pc) >> 26 != 5) throw StateError('Expected B at $pc');
    first = pc + word(pc).toSigned(26) * 4;
  } else {
    first = switch (bytes[pc]) {
      0xeb => pc + 2 + view.getInt8(pc + 1),
      0xe9 => pc + 5 + view.getInt32(pc + 1, .little),
      _ => throw StateError('Expected JMP at $pc'),
    };
  }
  var end = first;
  while (end < pc) {
    if (arm64) {
      if (word(end) >> 24 == 0x54) break;
      end += 4;
    } else {
      final b = bytes[end];
      if (b >= 0x70 && b < 0x80 || b == 0x0f) break;
      end += _grantInstruction(bytes, end);
    }
  }
  return _grantCode(bytes, arm64, first, end);
}

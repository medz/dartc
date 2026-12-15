part of 'formal.dart';

/// In the nonempty arm only the second allocation is returned after the
/// collecting call. Decode its preserved register from the machine code.
/// Erase the information that the address is a root in a second emission.
Future<void> _grantRoots(List<String> lines) async {
  final library = await _userMir('test/collection/grants.dart');
  final caller = library.values.singleWhere(
    (f) => f.declaration.name == 'select',
  );
  final chain = library.keys.singleWhere((d) => d.name == 'chain');
  final body = LeafInliner(library)
      .inline(caller, maxValues: arm.maxValues ~/ 2)
      .optimize();
  final counts = {
    for (final f in library.values) f.declaration: f.parameters.length,
    allocateObject: 2,
  };
  verifyMir(body, .functionOptimization, counts);
  final [(_, first), (second, _)] = [
    for (final (id, op) in body.blocks.first.definitions)
      if (op is NewInstance) (id, op),
  ];
  final width = heapFormat.allocationSize(first.fields);
  final call = body.blocks.singleWhere(
    (b) => b.definitions.any(
      (d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == chain,
    ),
  );
  final returns = body.blocks.singleWhere(
    (b) => b.end is Return && (b.end as Return).value == second,
  );
  final reached = {call.id};
  final work = [call];
  while (work.isNotEmpty) {
    for (final e in work.removeLast().end.edges) {
      if (reached.add(e.block)) {
        work.add(body.blocks.firstWhere((b) => b.id == e.block));
      }
    }
  }
  if (!reached.contains(returns.id)) {
    throw StateError('Expected live grant member.');
  }
  final code = body.lower(
    heapCalls: (collecting: {chain}, retainingNothing: {}, givingBack: {}),
  );
  verifyLir(code, counts);
  final broken = code.withBlocks([
    for (final b in code.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [
          for (final (id, op) in b.definitions)
            (
              id,
              op is ObjectAddress && id == second
                  ? AddI64(op.left, op.right)
                  : op,
            ),
        ],
        b.end,
        cold: b.cold,
      ),
  ]);
  verifyLir(broken, counts);
  for (final target in Target.values) {
    _grantFrame(lines, target, code, broken, chain, width);
  }
}

void _grantFrame(
  List<String> lines,
  Target target,
  LirFunction code,
  LirFunction broken,
  Declaration chain,
  int width,
) {
  final a64 = target != Target.linuxX64;
  String name(Declaration d) => d.name;
  TextSection emit(LirFunction body) => TextSection.assemble([
    a64
        ? arm.compileFunction(body, 'select', name)
        : compileFunction(body, 'select', name),
  ]);
  final section = emit(code);
  final fault = emit(broken);
  if (base64.encode(fault.bytes) != base64.encode(section.bytes)) {
    throw StateError('An erased reference changed machine instructions.');
  }
  final pc =
      section.relocations
          .singleWhere((r) => r.kind.isCall && r.symbol == name(chain))
          .offset +
      4;
  final bytes = section.bytes;
  final before = _grantCode(bytes, a64, 0, pc - (a64 ? 4 : 5));
  final after = _grantCode(bytes, a64, pc, bytes.length);
  void check(Safepoint point, bool valid) {
    lines.add(
      'example : grants.covers $a64 $before $after $width '
      '${point.registers} ${point.slots} = $valid := by decide +kernel',
    );
  }

  Safepoint at(TextSection text) =>
      text.safepoints.singleWhere((p) => p.offset == pc);
  check(at(section), true);
  check(at(fault), false);
  check(
    Safepoint(pc, const [], registers: [at(section).registers.single + 1]),
    false,
  );
}

List<List<int>> _grantCode(Uint8List bytes, bool a64, int start, int end) {
  if (a64) {
    final words = ByteData.sublistView(bytes);
    return [
      for (var i = start; i < end; i += 4) [words.getUint32(i, .little)],
    ];
  }
  final result = <List<int>>[];
  for (var pc = start; pc < end;) {
    final next = pc + _grantInstruction(bytes, pc);
    if (next > end) throw StateError('Call inside instruction at $pc');
    result.add(bytes.sublist(pc, next));
    pc = next;
  }
  return result;
}

/// Lengths of the x64 operations in the allocating caller.
int _grantInstruction(Uint8List bytes, int pc) {
  final at = bytes[pc] & 0xf0 == 0x40 ? pc + 1 : pc;
  final opcode = bytes[at];
  final prefix = at - pc;
  switch (opcode) {
    case >= 0x50 && <= 0x5f || 0xc9 || 0xc3:
      return prefix + 1;
    case >= 0x70 && <= 0x7f || 0xeb:
      return prefix + 2;
    case >= 0xb8 && <= 0xbf || 0xe8 || 0xe9:
      return prefix + 5;
    case 0x0f:
      return prefix +
          switch (bytes[at + 1]) {
            >= 0x80 && <= 0x8f => 6,
            0x94 || 0xb6 => 3,
            _ => throw StateError('Unexpected x64 condition at $pc'),
          };
    case 0x31 || 0x39 || 0x81 || 0x83 || 0x85 || 0x89 || 0x8b || 0x8d || 0xc7:
      final mode = bytes[at + 1] >> 6, base = bytes[at + 1] & 7;
      final index = mode != 3 && base == 4 ? 1 : 0;
      final disp = switch (mode) {
        0 => base == 5 ? 4 : 0,
        1 => 1,
        2 => 4,
        _ => 0,
      };
      final literal = switch (opcode) {
        0xc7 || 0x81 => 4,
        0x83 => 1,
        _ => 0,
      };
      return prefix + 2 + index + disp + literal;
    default:
      throw StateError('Unexpected x64 instruction at $pc');
  }
}

/// Compare the actual repeated calls to the expansion before lowering.
/// Then execute the LIR over dirty storage with joint and separate grants.
Future<void> _terminalGrants(List<String> lines) async {
  final library = await _userMir('bench/programs/trees.dart');
  final make = library.values.singleWhere((f) => f.declaration.name == 'make');
  final tree = LeafInliner(library).inline(make, maxValues: arm.maxValues ~/ 2);
  _grantTrace(lines, tree, 1);
  _grantTrace(lines, _multipleCalls(), 13);
  final other = _multipleCalls(unequal: true);
  if (other.optimize().blocks.length != other.blocks.length) {
    throw StateError('Unequal calls cannot share the termination test');
  }
}

void _grantTrace(List<String> lines, MirFunction source, int input) {
  final id = source.declaration;
  final arities = {id: 1, allocateObject: 2};
  final optimized = source.optimize();
  verifyMir(source, .libraryOptimization, arities);
  verifyMir(optimized, .functionOptimization, arities);
  String encode(MirOp op) => _chainOp(op, id);
  final check =
      'grants.accepts ${_leanBlocks(source, encode)} '
      '${_leanBlocks(optimized, encode)} ${_HeapTrace.arena} $input';
  for (final single in [false, true]) {
    final code = optimized.lower(
      everyAllocation: single,
      heapCalls: (collecting: {id}, retainingNothing: {}, givingBack: {}),
    );
    verifyLir(code, arities);
    final m = _HeapTrace(4, false)..grants.clear();
    m.code[id] = code;
    for (var i = 0; i < 256; i += 8) {
      m.store(_HeapTrace.arena + i, -1);
    }
    final result = m.call(id, [input]);
    final bytes = m.grants.fold<int>(0, (a, b) => a + b);
    final words = [
      for (var i = 0; i < bytes; i += 8) m.load(_HeapTrace.arena + i),
    ];
    void observe(List<int> parts, int value, List<int> data, bool accepted) {
      lines.add(
        'example : $check $single ⟨$parts,$value,$data⟩ = $accepted := by decide +kernel',
      );
    }

    observe(m.grants, result, words, true);
    if (!single) {
      observe([bytes - 8], result, words, false);
      observe(m.grants, _HeapTrace.arena, words, false);
      final first = (result - _HeapTrace.arena) ~/ 8 + 1;
      // Distinct children with identical payloads must stay distinct.
      observe(m.grants, result, [...words]..[first + 1] = words[first], false);
    }
  }
}

/// Three children, two tags, a nonzero base case and a different step.
MirFunction _multipleCalls({bool unequal = false}) {
  const v = ValueId.new;
  const signature = CallSignature(returnsReference: true);
  final step = <(ValueId, MirOp)>[];
  final children = <ValueId>[];
  ValueId add(MirOp op) {
    final id = v(step.length + 8);
    step.add((id, op));
    return id;
  }

  for (var i = 0; i < 3; i++) {
    final delta = add(IntLiteral(unequal && i == 1 ? 6 : 7));
    final n = add(IntSubtract(v(0), delta));
    children.add(add(StaticCall(_self, [n], signature: signature)));
  }
  final parent = add(NewInstance(2, 3, storage: .heap));
  for (final (i, child) in children.indexed) {
    add(WriteField(parent, i, child, reference: true));
  }
  return MirFunction(_self, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [(v(1), IntLiteral(6)), (v(2), WordEquals(v(1), v(0)))],
      Branch(v(2), Edge(BlockId(1)), Edge(BlockId(2))),
    ),
    BasicBlock(BlockId(1), [], [
      (v(3), NewInstance(1, 3, storage: .heap)),
      (v(4), WriteField(v(3), 0, v(0))),
    ], Return(v(3))),
    BasicBlock(BlockId(2), [], step, Return(parent)),
  ], signature: signature);
}

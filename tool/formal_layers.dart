part of 'formal.dart';

/// Start with the original program. Check the source constructor, its
/// optimized body, the original recursive reduction and the lowered
/// instructions running on nonzero storage.
Future<int> _layers(List<String> lines) async {
  var checked = 0;
  final random = Random(304);
  for (final (path, makeName, readName, high) in [
    ('bench/programs/trees.dart', 'make', 'count', 16),
    ('test/collection/layers.dart', 'grow', 'weight', 3),
  ]) {
    final library = await _userMir(path);
    final inliner = LeafInliner(library);
    MirFunction get(String name) => inliner.inline(
      library.values.singleWhere(
        (f) => f.declaration.name.split('<').first == name,
      ),
      maxValues: arm.maxValues ~/ 2,
    );
    final source = get(makeName);
    final make = source.optimize(),
        read = get(readName).optimize(),
        main = get('main').optimize();
    final (builder, reader, owner) = (
      make.declaration,
      read.declaration,
      main.declaration,
    );
    final bodies = [make, read, main];
    final calls = (
      collecting: {builder, owner},
      retainingNothing: {reader, builder},
      givingBack: <Declaration>{},
    );
    final inputs = CallInputs(_byDeclaration(bodies), [owner], closed: calls);
    final counts = {
      for (final f in library.values) f.declaration: f.parameters.length,
      for (final f in main.callees)
        if (f.name.startsWith('print<')) f: 1,
      allocateObject: 2,
      decimalText: 2,
      commandError: 1,
    };
    _destinationChecks(lines, bodies, main, make, calls, counts);
    final arities = inputs.arities(counts)!;
    if (arities[builder] != 2) throw StateError('No destination for $builder');
    LirFunction lower(MirFunction f) {
      verifyMir(f, .functionOptimization, counts);
      final out = f.lower(inputs: inputs, heapCalls: calls, literal: (s) => s);
      verifyLir(out, arities);
      return out;
    }

    final grow = lower(make), fold = lower(read);
    final allocation = source.blocks
        .expand((b) => b.definitions)
        .map((d) => d.$2)
        .whereType<NewInstance>()
        .first;
    final k = allocation.fields, tag = allocation.classTag!;
    final entry = lower(main);
    _layerCaller(lines, entry, builder, reader, k, tag, high);
    _initialCases(lines, entry, [grow, fold], k, tag);
    String node(MirOp op) => _chainOp(op, builder);
    final name = 'tree$k';
    lines.add(
      'def $name := layers.accepts ${_leanBlocks(source, node)} '
      '${_leanBlocks(make, node)} ${_leanBlocks(read, (op) => _sumArm(op, reader))}',
    );
    for (final d in [0, 1, 2, if (k == 2) 3]) {
      final base = _HeapTrace.arena + 8 * random.nextInt(64);
      _layerImage(lines, name, grow, fold, k, d, tag, base);
      checked++;
    }
  }
  return checked;
}

String _sumArm(MirOp op, Declaration reader) => switch (op) {
  ReadField(:final receiver, :final field, reference: true) =>
    '(.read ${receiver.index} $field)',
  IsNull(:final value) => '(.other 6 [${value.index}])',
  IntLiteral(:final value) => '(.lit ${BigInt.from(value).toUnsigned(64)})',
  StaticCall(:final target, :final arguments) when target == reader =>
    '(.call ${_values(arguments)})',
  IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
  _ => throw StateError('Unexpected reduction $op'),
};

void _layerImage(
  List<String> lines,
  String name,
  LirFunction make,
  LirFunction read,
  int k,
  int depth,
  int tag,
  int base,
) {
  final m = _HeapTrace(4, false, open: false);
  m.code[make.declaration] = make;
  m.code[read.declaration] = read;
  final writes = <int>[], reads = <int>[];
  for (var at = base - 8; at < base + 1024; at += 8) {
    m.store(at, -1);
  }
  m.observeWrite = (address, size) {
    if (size != 8) throw StateError('Partial store');
    writes.add(address);
  };
  m.observeBytes = (_, at, size) {
    if (size != 8) throw StateError('Partial read');
    reads.add(at);
  };
  final root = m.call(make.declaration, [depth, base]);
  final result = m.call(read.declaration, [root]);
  final image = [
    for (var at = base; at < base + writes.length * 8; at += 8) m.load(at),
  ];
  void see(
    bool valid, {
    List<int>? data,
    int? answer,
    int? address,
    List<int>? stores,
    List<int>? loads,
  }) {
    lines.add(
      'example : $name $base $tag $k $depth ⟨${address ?? root},'
      '${data ?? image},${stores ?? writes},${loads ?? reads},'
      '${BigInt.from(answer ?? result).toUnsigned(64)}⟩ = $valid := by decide +kernel',
    );
  }

  see(true);
  if (depth != 1) return;
  final last = (root - base) ~/ 8;
  see(false, address: base);
  see(false, data: [...image]..[last] = tag + 1);
  see(false, data: [...image]..[last + 1] = image[last + 2]);
  see(false, data: [...image]..[1] = root);
  see(false, stores: writes.sublist(1));
  see(false, loads: [...reads]..[0] += 8);
  see(false, loads: [reads.first]);
  see(false, loads: [...reads, reads.last]);
  see(false, answer: result + 1);
}

/// The caller is checked after lowering. Use the input loop limit, and
/// follow its passing branch to propose a set of protected blocks.
/// Lean checks every edge, all incoming values and both destinations.
void _layerCaller(
  List<String> lines,
  LirFunction f,
  Declaration make,
  Declaration read,
  int k,
  int tag,
  int high,
) {
  final definitions = {
    for (final b in f.blocks)
      for (final (v, op) in b.definitions) v: op,
  };
  final [kept, temp] = [
    for (final b in f.blocks)
      for (final (_, op) in b.definitions)
        if (op is CallDirect && op.target == make) (b.id, op.arguments),
  ];
  final [rank, destination] = temp.$2;
  final head = f.blocks.singleWhere((b) => b.parameters.contains(rank));
  final inside = _covered(f, head);
  final split = definitions[destination] as ObjectAddress;
  final call = definitions[split.left] as CallDirect;
  int bits(ValueId v) => (definitions[v] as ConstI64).bits;
  final depth = bits(kept.$2.first),
      offset = bits(split.right),
      total = bits(call.arguments.last);
  final name = 'caller$k';
  String encode(WordOp op) => _areaWord(op, make, read);
  lines.add('def $name : mir.Fn := ${_leanBlocks(f, encode)}');
  void see(
    bool ok, {
    int? limit,
    int? cut,
    int? size,
    List<int>? blocks,
    WordOp? replaced,
    WordOp? by,
  }) {
    final code = replaced == null
        ? name
        : _leanBlocks(f, (op) => encode(identical(op, replaced) ? by! : op));
    lines.add(
      'example : layers.reserves $code ⟨${head.id.index},${rank.index},'
      '${limit ?? high},${blocks ?? inside}⟩ $tag $k ${heapFormat.reservationBytes} '
      '⟨$depth,${cut ?? offset},${size ?? total},${temp.$1.index}⟩ = $ok := by decide +kernel',
    );
  }

  see(true);
  see(false, blocks: [...inside, head.id.index]);
  see(false, blocks: [...inside]..remove(temp.$1.index));
  see(false, limit: high - 1);
  // Move the encoded offset AND the claimed offset together.
  see(
    false,
    cut: offset - 8,
    replaced: definitions[split.right]!,
    by: ConstI64(offset - 8),
  );
  see(
    false,
    size: total - 8,
    replaced: definitions[call.arguments.last]!,
    by: ConstI64(total - 8),
  );
  for (final (op, replacement) in _faults(
    definitions,
    head,
    destination,
    make,
  )) {
    see(false, replaced: op, by: replacement);
  }
}

Iterable<(WordOp, WordOp)> _faults(
  Map<ValueId, WordOp> definitions,
  BasicBlock<WordOp> head,
  ValueId destination,
  Declaration make,
) sync* {
  final test = head.definitions
      .map((d) => d.$2)
      .whereType<SignedLessI64>()
      .single;
  yield (test, SignedLessI64(test.right, test.left));
  final rank = head.parameters.single;
  final step = definitions.values.whereType<AddI64>().singleWhere(
    (a) => a.left == rank,
  );
  yield (definitions[step.right]!, ConstI64(0x7fffffffffffffff));
  final split = definitions[destination] as ObjectAddress;
  final build = definitions.values.whereType<CallDirect>().singleWhere(
    (op) => op.target == make && op.arguments.last == destination,
  );
  yield (
    build,
    CallDirect(make, [rank, split.left], signature: build.signature),
  );
  yield (
    build,
    CallDirect(
      make,
      build.arguments,
      signature: build.signature,
      collects: true,
    ),
  );
}

List<int> _covered(LirFunction f, BasicBlock<WordOp> head) {
  final blocks = {for (final b in f.blocks) b.id: b};
  final branch = head.end as Branch;
  final inside = <BlockId>{}, pending = [branch.yes.block];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (id == head.id || !inside.add(id)) continue;
    for (final e in blocks[id]!.end.edges) {
      pending.add(e.block);
    }
  }
  return [for (final b in inside) b.index];
}

String _areaWord(WordOp op, Declaration make, Declaration read) {
  final vs = _values(operandsOf(op));
  return switch (op) {
    ConstI64(:final bits) => '(.lit ${BigInt.from(bits).toUnsigned(64)})',
    SignedLessI64() => '(.other 0 $vs)',
    EqualI64() => '(.other 1 $vs)',
    CallDirect(:final target, collects: true) when target == allocateObject =>
      '(.other 3 $vs)',
    CallDirect(collects: true) || CallAddress() => '(.frame $vs)',
    CallDirect(:final target) when target == make => '(.call $vs)',
    CallDirect(:final target) when target == read => '(.other 2 $vs)',
    ObjectAddress() => '(.other 4 $vs)',
    AddI64(:final left, :final right) => '(.add ${left.index} ${right.index})',
    _ => '(.other 5 $vs)',
  };
}

/// A second client or an exported constructor must keep the ordinary
/// ABI. Derive the client list directly from MIR, before indexing calls.
void _destinationChecks(
  List<String> lines,
  List<MirFunction> bodies,
  MirFunction main,
  MirFunction builder,
  HeapCalls calls,
  Map<Declaration, int> counts,
) {
  final target = builder.declaration;
  const peer = (library: 'clients', name: 'other');
  const v = ValueId(0);
  final first = main.declaration;
  for (final (exported, other) in [
    (false, null),
    (true, null),
    (false, MirFunction(peer, main.blocks, signature: main.signature)),
    (
      false,
      MirFunction(peer, [
        BasicBlock(BlockId(0), [], [(v, FunctionReference(target))], Return(v)),
      ]),
    ),
  ]) {
    final roots = [first, if (exported) target, if (other != null) peer];
    final all = [...bodies, ?other];
    final clients = [main, ?other];
    final inputs = CallInputs(_byDeclaration(all), roots, closed: calls);
    var exposed = roots.contains(target);
    final arities = inputs.arities({
      ...counts,
      if (other != null) peer: other.parameters.length,
    })!;
    LirFunction lower(MirFunction f) => f.lower(
      inputs: inputs,
      heapCalls: calls,
      literal: (s) => s,
      symbol: (d) => d.name,
    );
    final n = lower(builder).parameters.length;
    if (n != arities[target]) {
      throw StateError('Unmatched reservation for $target');
    }
    final users = <int>[];
    final actual = <(int, int)>[];
    for (final (i, f) in clients.indexed) {
      for (final block in f.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is FunctionReference && op.target == target) exposed = true;
          if (op is StaticCall && op.target == target) users.add(i);
        }
      }
      for (final block in lower(f).blocks) {
        for (final (_, op) in block.definitions) {
          if (op is CallDirect && op.target == target) {
            actual.add((i, op.arguments.length));
          }
        }
      }
    }
    void check(List<(int, int)> values, bool ok) => lines.add(
      'example : layers.destination $exposed $users $n $values = $ok := by decide +kernel',
    );
    check(actual, true);
    check([...actual]..[0] = (actual.first.$1, n == 1 ? 2 : 1), false);
  }
}

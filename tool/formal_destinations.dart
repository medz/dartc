part of 'formal.dart';

/// This command passes a key into a mutating callee which itself calls a
/// reference-returning function. Follow the original calls and allocations
/// without consulting any destination computed by lowering.
Future<int> _destinations(List<String> lines) async {
  final dir = Directory.systemTemp.createTempSync('dartc-frames-');
  try {
    final entry = File('test/collection/properties.dart').absolute;
    final source = File('${dir.path}/properties.dart')
      ..writeAsStringSync(repeatedOperation('properties', entry, 32768));
    final all = await _userMir(source.path);
    final root = all.keys.singleWhere((d) => d.name == 'exercise');
    final reached = scopeRegistrations(_userCalls(all, root));
    final placed = placeInstances(
      LeafInliner(reached).inlineProducts(root, maxValues: arm.maxValues ~/ 2),
    );
    final leaves = LeafInliner(placed);
    final bodies = _userCalls({
      for (final f in placed.values)
        f.declaration: leaves
            .inline(f, maxValues: arm.maxValues ~/ 2)
            .optimize(),
    }, root);
    return _checkDestinations(lines, bodies, root);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

String _destinationOp(MirOp op, Map<Declaration, int> ids) => switch (op) {
  NewInstance(storage: .heap, :final fields) => '(.new $fields)',
  StaticCall(:final target, :final arguments) when ids.containsKey(target) =>
    '(.call ${[ids[target], ...arguments.map((a) => a.index)]})',
  ReadField(:final receiver, :final field) =>
    '(.read ${receiver.index} $field)',
  WriteField(:final receiver, :final field, :final value) =>
    '(.write ${receiver.index} $field ${value.index})',
  IntLiteral() ||
  NullLiteral() ||
  BinaryWord() ||
  IsNull() => '(.other 0 ${_values(mirInputs(op))})',
  _ => '(.other 1 ${_values(mirInputs(op))})',
};

/// Include the address actually consumed at the call. A correctly sized
/// reservation passed in the wrong argument must still fail.
List<(int, List<int>, List<int>)> _destinationsOf(
  LirFunction code,
  Map<Declaration, int> ids,
  Map<Declaration, int> arities,
) {
  final constants = <ValueId, int>{};
  final locations = <ValueId, List<int>>{};
  final calls = <ValueId, (int, List<int>, List<int>)>{};
  for (final b in code.blocks) {
    for (final (id, op) in b.definitions) {
      switch (op) {
        case ConstI64(:final bits):
          constants[id] = bits;
        case StackSpace(:final bytes):
          locations[id] = [bytes];
        case ObjectAddress(:final left, :final right):
          locations[id] = [left.index, constants[right]!];
        case CallDirect(:final target, :final arguments, collects: false):
          final args = arguments.toList();
          final location = args.length == arities[target]
              ? <int>[]
              : locations.remove(args.removeLast())!;
          calls[id] = (
            id.index,
            [ids[target]!, ...args.map((a) => a.index)],
            location,
          );
        case CallDirect() || CallAddress() || DataAddress():
          throw StateError('A private command entered a service');
        default:
          break;
      }
    }
  }
  return [
    for (final b in code.blocks)
      for (final (id, op) in b.definitions)
        if (locations[id] case final address?)
          (id.index, <int>[], address)
        else if (op is CallDirect)
          calls[id]!,
  ];
}

int _checkDestinations(
  List<String> lines,
  Map<Declaration, MirFunction> bodies,
  Declaration root,
) {
  final local = bodies.keys.toSet();
  final order = calleeOrder(
    local,
    (id) => bodies[id]!.callees.where(local.contains),
  );
  final ids = {
    readProperty: 0,
    updateProperty: 1,
    for (final (i, d) in order.indexed) d: i + 2,
  };
  final arities = {
    ...libraryServices,
    for (final f in bodies.values) f.declaration: f.parameters.length,
  };
  final HeapCalls calls = (
    collecting: {...local, updateProperty},
    retainingNothing: {},
  );
  final inputs = CallInputs(bodies, [root], closed: calls, frameBytes: 4096);
  if (!inputs.frameOnly) return 0;
  final names = <String>[];
  lines.add('section\nopen destinations');
  lines.add('private def prior2 : List Nat := [0,32]');
  for (final d in order) {
    final f = bodies[d]!, n = ids[d]!;
    final name = 'frameCase$n';
    verifyMir(f, .functionOptimization, arities);
    final code = f.lower(
      inputs: inputs,
      heapCalls: calls,
      needsClassTags: false,
    );
    verifyLir(code, inputs.arities(arities)!);
    final sig = f.signature;
    final refs = sig.references.isNotEmpty || sig.returnsReference;
    final source = _leanBlocks(f, (op) => _destinationOp(op, ids));
    final sites = _destinationsOf(code, ids, arities);
    final outs = [
      for (final b in code.blocks)
        if (b.end case Return(:final value)) value.index,
    ];
    lines.add(
      'private def $name : destinations.Body := ⟨$source,${d == root},$refs,${_values(code.parameters)},$sites,$outs⟩',
    );
    lines.add(
      'private def prior${n + 1} := prior$n ++ [request prior$n $name]',
    );
    names.add(name);
    _corruptDestinations(lines, f, code, sites, ids, name, n, d == root);
  }
  _refuseEscape(bodies, root, calls);
  if (order.length != bodies.length) return 0;
  lines.add('example : accepts prior2 4096 $names = true := by decide +kernel');
  lines.add('example : accepts prior2 8 $names = false := by decide +kernel');
  lines.add('end');
  return names.length;
}

void _corruptDestinations(
  List<String> lines,
  MirFunction f,
  LirFunction code,
  List<(int, List<int>, List<int>)> sites,
  Map<Declaration, int> ids,
  String name,
  int n,
  bool root,
) {
  void refuse(String change) {
    lines.add(
      'example : valid prior$n 4096 { $name with $change } = false := by decide +kernel',
    );
  }

  if (code.parameters.length > f.parameters.length) {
    refuse('root := true');
    refuse('params := ${_values(f.parameters)}');
    final parts = sites.where((s) => s.$3.length == 2).toList();
    final offset = parts[1].$3.last;
    parts[1].$3[1] = parts.first.$3.last;
    refuse('sites := $sites');
    parts[1].$3[1] = offset;
    parts[1].$3[0] = f.parameters.first.index;
    refuse('sites := $sites');
  }
  if (f.blocks.any((b) => b.end is Branch) &&
      code.parameters.length > f.parameters.length) {
    final loop = f.withBlocks([
      for (final b in f.blocks)
        if (b.end case Branch(:final condition, :final no))
          BasicBlock(
            b.id,
            b.parameters,
            b.definitions,
            Branch(condition, Edge(b.id, b.parameters), no),
          )
        else
          b,
    ]);
    refuse('input := ${_leanBlocks(loop, (op) => _destinationOp(op, ids))}');
  }
  if (root) {
    refuse('references := true');
    refuse('returns := []');
    final unknown = _leanBlocks(
      f,
      (op) => op is IntLiteral ? '(.other 1 [])' : _destinationOp(op, ids),
    );
    refuse('input := $unknown');
    refuse('sites := ${sites.skip(1).toList()}');
    _destinationEntry(lines, code, 'prior$n $name');
  }
}

void _refuseEscape(
  Map<Declaration, MirFunction> bodies,
  Declaration root,
  HeapCalls calls,
) {
  final f = bodies[root]!;
  final call = f.blocks.single.definitions
      .map((d) => d.$2)
      .whereType<StaticCall>()
      .single;
  final key = call.arguments.single;
  void reject(MirFunction source, {int budget = 4096, Declaration? extra}) {
    final inputs = CallInputs(
      {...bodies, root: source},
      [root, ?extra],
      closed: calls,
      frameBytes: budget,
    );
    if (inputs.frameOnly) throw StateError('Unsafe caller-owned storage');
  }

  reject(f, budget: 8);
  reject(f, extra: call.target);
  for (final op in [
    KeepAlive(key),
    FunctionReference(call.target),
    StaticCall(root, f.parameters),
    StaticCall((library: 'foreign', name: 'publish'), [key]),
    WriteCell(f.parameters.single, 0, key),
  ]) {
    reject(_edit(f, (d) => [if (d.$2 == call) (ValueId(f.valueLimit), op), d]));
  }
  final b = f.blocks.single;
  reject(
    f.withBlocks([
      BasicBlock(
        b.id,
        b.parameters,
        b.definitions,
        Jump(Edge(b.id, b.parameters)),
      ),
    ]),
  );
}

void _destinationEntry(List<String> lines, LirFunction code, String spec) {
  String name(Declaration d) => d.name;
  for (final target in Target.values) {
    final a = target != Target.linuxX64;
    final text = TextSection.assemble([
      a
          ? arm.compileFunction(code, 'root', name)
          : compileFunction(code, 'root', name),
    ]);
    final call = text.relocations.singleWhere((r) => r.kind.isCall);
    final callee = code.blocks.single.definitions
        .map((d) => d.$2)
        .whereType<CallDirect>()
        .single;
    if (call.symbol != name(callee.target) || text.safepoints.isNotEmpty) {
      throw StateError('Expected one direct, noncollecting call');
    }
    final pc = call.offset - (a ? 0 : 1);
    final words = _grantCode(text.bytes, a, 0, text.bytes.length);
    void check(bool ok) => lines.add(
      'example : destinations.entry $spec $a $pc $words = $ok := by decide +kernel',
    );
    check(true);
    if (a) {
      words[6][0] += 8 << 10;
    } else {
      words[6][4] += 8;
    }
    check(false);
  }
}

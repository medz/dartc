part of 'formal.dart';

const _outsideCall = (library: 'formal', name: 'outside');

var _regionPrograms = 0, _retaining = 0, _stretches = 0;

/// A Lean file in which the proved checker must accept what
/// [storedParameters] and [MirRegions.regions] find for programs that a
/// fixed seed generates. Regions are found as if every call could collect
/// and none gave back, which finds the most; those sets only narrow them.
String _regions() {
  final lines = ['import dartc.optimize.regions', 'open regions'];
  final random = Random(6);
  for (var i = 0; i < 200; i++) {
    final bodies = _heapProgram(random);
    final stored = storedParameters(bodies);
    final retaining = {
      for (final MapEntry(key: id, value: s) in stored.entries)
        if (s.isEmpty) id,
    };
    final calls = (
      collecting: bodies.keys.toSet(),
      retainingNothing: retaining,
      givingBack: <Declaration>{},
    );
    final number = {for (final (i, id) in bodies.keys.indexed) id: i};
    final regions = [
      for (final MapEntry(key: id, value: body) in bodies.entries)
        for (final MapEntry(key: block, value: stretches)
            in body.regions(calls).entries)
          for (final MapEntry(key: start, value: end) in stretches.entries)
            '(${number[id]}, ${block.index}, $start, $end)',
    ];
    _regionPrograms++;
    _retaining += retaining.length;
    _stretches += regions.length;
    final program = [
      for (final MapEntry(key: id, value: body) in bodies.entries)
        '(${number[id]}, ${_regionFn(body, number)})',
    ];
    final writes = [
      for (final MapEntry(key: id, value: s) in stored.entries)
        '(${number[id]}, [${s.join(', ')}])',
    ];
    lines.add(
      'example : regionsOk [${program.join(', ')}] [${writes.join(', ')}] '
      '[${retaining.map((id) => number[id]).join(', ')}] '
      '[${regions.join(', ')}] = true := by decide +kernel',
    );
  }
  return '${lines.join('\n')}\n';
}

/// Two to five functions with reference and integer parameters, some of
/// which return a reference. Their blocks make objects, read and write their
/// fields, compute with integers and call each other and a function outside.
Map<Declaration, MirFunction> _heapProgram(Random random) {
  final count = 2 + random.nextInt(4);
  final names = [
    for (var i = 0; i < count; i++) (library: 'formal', name: 'f$i'),
  ];
  final kinds = [
    for (var i = 0; i < count; i++)
      [for (var p = random.nextInt(3); p > 0; p--) random.nextBool()],
  ];
  final returns = [for (var i = 0; i < count; i++) random.nextBool()];
  return {
    for (var i = 0; i < count; i++)
      names[i]: _regionBody(random, names, kinds, returns, i),
  };
}

/// Function [i] of [_heapProgram]: an entry and up to two more blocks, which
/// edges enter only after the entry.
MirFunction _regionBody(
  Random random,
  List<Declaration> names,
  List<List<bool>> kinds,
  List<bool> returns,
  int i,
) {
  var next = 0;
  ValueId fresh() => ValueId(next++);
  final count = 1 + random.nextInt(3);
  final parameters = [
    [for (final reference in kinds[i]) (fresh(), reference)],
    for (var b = 1; b < count; b++)
      [
        for (var p = random.nextInt(3); p > 0; p--)
          (fresh(), random.nextBool()),
      ],
  ];
  return MirFunction(names[i], [
    for (var b = 0; b < count; b++)
      _regionBlock(random, b, parameters, names, kinds, returns, i, fresh),
  ], signature: CallSignature(returnsReference: returns[i]));
}

/// Block [b] of [_regionBody], whose values are typed as references or
/// integers and used as such.
BasicBlock<MirOp> _regionBlock(
  Random random,
  int b,
  List<List<(ValueId, bool)>> parameters,
  List<Declaration> names,
  List<List<bool>> kinds,
  List<bool> returns,
  int i,
  ValueId Function() fresh,
) {
  final references = [
    for (final (v, r) in parameters[b])
      if (r) v,
  ];
  final integers = [
    for (final (v, r) in parameters[b])
      if (!r) v,
  ];
  final definitions = <(ValueId, MirOp)>[];
  ValueId define(MirOp op, {bool? reference}) {
    final value = fresh();
    definitions.add((value, op));
    if (reference != null) (reference ? references : integers).add(value);
    return value;
  }

  ValueId integer() => integers.isEmpty || random.nextInt(4) == 0
      ? define(IntLiteral(random.nextInt(9)), reference: false)
      : integers[random.nextInt(integers.length)];
  ValueId reference() => references.isEmpty || random.nextInt(4) == 0
      ? define(NewInstance(0, 2, storage: .heap), reference: true)
      : references[random.nextInt(references.length)];
  ValueId typed(bool r) => r ? reference() : integer();

  for (var d = 2 + random.nextInt(6); d > 0; d--) {
    switch (random.nextInt(9)) {
      case 0:
        define(NewInstance(0, 2, storage: .heap), reference: true);
      case 1:
        final r = random.nextBool();
        define(
          WriteField(reference(), random.nextInt(2), typed(r), reference: r),
        );
      case 2:
        define(
          ReadField(reference(), random.nextInt(2), reference: true),
          reference: true,
        );
      case 3:
        define(IntAdd(integer(), integer()), reference: false);
      case 4:
        define(StaticCall(_outsideCall, [integer()]), reference: false);
      default:
        final j = random.nextInt(names.length);
        define(
          StaticCall(names[j], [
            for (final r in kinds[j]) typed(r),
          ], signature: CallSignature(returnsReference: returns[j])),
          reference: returns[j],
        );
    }
  }
  final end = _regionEnd(random, parameters, returns[i], typed, integer);
  return BasicBlock(
    BlockId(b),
    [for (final (v, _) in parameters[b]) v],
    definitions,
    end,
  );
}

/// A return of a value of the function's result type, or a jump or branch to
/// a block after the entry.
Transfer _regionEnd(
  Random random,
  List<List<(ValueId, bool)>> parameters,
  bool returnsReference,
  ValueId Function(bool reference) typed,
  ValueId Function() integer,
) {
  final count = parameters.length;
  Edge edge() {
    final to = 1 + random.nextInt(count - 1);
    return Edge(BlockId(to), [for (final (_, r) in parameters[to]) typed(r)]);
  }

  return count == 1 || random.nextInt(3) == 0
      ? Return(typed(returnsReference))
      : random.nextBool()
      ? Jump(edge())
      : Branch(integer(), edge(), edge());
}

/// [body] as a Lean function of the region model, calling functions by
/// their numbers in [number].
String _regionFn(MirFunction body, Map<Declaration, int> number) {
  String values(Iterable<ValueId> vs) =>
      '[${vs.map((v) => v.index).join(', ')}]';
  String op(MirOp op) => switch (op) {
    NewInstance() => '.new',
    WriteField(:final receiver, :final field, :final value, :final reference) =>
      '(.write ${receiver.index} $field ${value.index} $reference)',
    ReadField(:final receiver, :final field) =>
      '(.read ${receiver.index} $field)',
    IntLiteral() ||
    NullLiteral() ||
    IntAdd() ||
    IntSubtract() ||
    IntMultiply() ||
    IntLess() ||
    WordEquals() ||
    IsNull() => '(.scalar ${values(mirInputs(op))})',
    StaticCall(:final target, :final arguments, :final signature)
        when number.containsKey(target) =>
      '(.call ${number[target]} ${values(arguments)} '
          '${signature.returnsReference})',
    StaticCall() ||
    Invoke() ||
    WriteBinding() => '(.escape ${values(mirInputs(op))})',
    _ => '(.other ${values(mirInputs(op))})',
  };
  String edge(Edge e) => '${e.block.index} ${values(e.arguments)}';
  String end(Transfer t) => switch (t) {
    Return(:final value) => '(.ret ${value.index})',
    Jump(edge: final e) => '(.jump ${edge(e)})',
    Branch(:final condition, :final yes, :final no) =>
      '(.branch ${condition.index} ${edge(yes)} ${edge(no)})',
  };
  return '[${[
    for (final b in body.blocks) '⟨${b.id.index}, ${values(b.parameters)}, [${[for (final (v, o) in b.definitions) '(${v.index}, ${op(o)})'].join(', ')}], ${end(b.end)}⟩',
  ].join(', ')}]';
}

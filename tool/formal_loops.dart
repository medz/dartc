part of 'formal.dart';

const _self = (library: 'formal', name: 'self');
const _outside = (library: 'formal', name: 'outside');

var _summed = 0, _constructed = 0;

/// A Lean file in which the proved checker must accept what [accumulateSums]
/// writes for each function that a fixed seed generates and it rewrites.
String _accumulators() {
  final lines = ['import dartc.optimize.accumulators', 'open accumulators mir'];
  final random = Random(4);
  for (var i = 0; i < 400; i++) {
    final body = _summing(random);
    final loop = accumulateSums(body);
    if (identical(loop, body)) continue;
    _summed++;
    lines.add(
      'example : accepts ${body.valueLimit} ${_mir(body)} ${_mir(loop)} = true '
      ':= by decide +kernel',
    );
  }
  return '${lines.join('\n')}\n';
}

/// A function of up to five blocks that compute with integers, call a
/// function outside and sometimes make storage in the frame, return, jump and
/// branch, some of which return a value
/// added to a call of the function itself, directly or through a block that
/// returns its parameter.
MirFunction _summing(Random random) {
  var next = 0;
  ValueId fresh() => ValueId(next++);
  final count = 2 + random.nextInt(4), arity = 1 + random.nextInt(3);
  final returning = random.nextBool() ? count - 1 : null;
  final parameters = [
    for (var b = 0; b < count; b++)
      [
        for (
          var i = 0;
          i <
              switch (b) {
                0 => arity,
                _ when b == returning => 1,
                _ => random.nextInt(3),
              };
          i++
        )
          fresh(),
      ],
  ];
  return MirFunction(_self, [
    for (var b = 0; b < count; b++)
      if (b == returning)
        BasicBlock(
          BlockId(b),
          parameters[b],
          const [],
          Return(parameters[b][0]),
        )
      else
        _summingBlock(random, b, parameters, returning, fresh),
  ]);
}

/// Block [b] of [_summing], which returns, jumps or branches, or returns a
/// value added to a call of the function itself.
BasicBlock<MirOp> _summingBlock(
  Random random,
  int b,
  List<List<ValueId>> parameters,
  int? returning,
  ValueId Function() fresh,
) {
  final count = parameters.length, arity = parameters.first.length;
  final values = [...parameters[b]];
  final definitions = <(ValueId, MirOp)>[];
  ValueId pick() => values[random.nextInt(values.length)];
  List<ValueId> some(int n) => [for (var i = 0; i < n; i++) pick()];
  ValueId define(MirOp op) {
    final value = fresh();
    definitions.add((value, op));
    values.add(value);
    return value;
  }

  define(IntLiteral(random.nextInt(100) - 50));
  for (var d = random.nextInt(4); d > 0; d--) {
    define(switch (random.nextInt(7)) {
      0 || 1 => IntAdd(pick(), pick()),
      2 || 3 => IntSubtract(pick(), pick()),
      4 => NewInstance(0, 1),
      _ => StaticCall(_outside, [pick()]),
    });
  }
  Edge edge() {
    final to = random.nextInt(count);
    return Edge(BlockId(to), some(parameters[to].length));
  }

  final Transfer end;
  if (random.nextInt(3) == 0) {
    final added = pick();
    final call = define(StaticCall(_self, some(arity)));
    final sum = define(
      random.nextBool() ? IntAdd(added, call) : IntAdd(call, added),
    );
    end = returning != null && random.nextBool()
        ? Jump(Edge(BlockId(returning), [sum]))
        : Return(sum);
  } else {
    end = switch (random.nextInt(3)) {
      0 => Return(pick()),
      1 => Jump(edge()),
      _ => Branch(pick(), edge(), edge()),
    };
  }
  return BasicBlock(BlockId(b), parameters[b], definitions, end);
}

/// A Lean file in which the proved checker must accept what
/// [constructInLoops] writes for each function that a fixed seed generates
/// and it rewrites, with the field the loop leaves open.
String _constructions() {
  final lines = [
    'import dartc.optimize.constructions',
    'open constructions mir',
  ];
  final random = Random(5);
  for (var i = 0; i < 400; i++) {
    final body = _constructing(random);
    final loop = constructInLoops(body);
    if (identical(loop, body)) continue;
    _constructed++;
    final field = [
      for (final block in loop.blocks.skip(1))
        if (block.definitions.lastOrNull?.$2
            case WriteField(:final receiver, :final field)
            when receiver == block.parameters.last)
          field,
    ].first;
    lines.add(
      'example : accepts ${body.valueLimit} $field ${_mir(body)} '
      '${_mir(loop)} = true := by decide +kernel',
    );
  }
  return '${lines.join('\n')}\n';
}

/// A function of up to five blocks shaped as [_summing] makes them, whose
/// arms make an object after calling the function itself and write the
/// call's result and other values into its fields.
MirFunction _constructing(Random random) {
  var next = 0;
  ValueId fresh() => ValueId(next++);
  final count = 2 + random.nextInt(4), arity = 1 + random.nextInt(3);
  final returning = random.nextBool() ? count - 1 : null;
  final field = random.nextInt(3);
  final parameters = [
    for (var b = 0; b < count; b++)
      [
        for (
          var i = 0;
          i <
              switch (b) {
                0 => arity,
                _ when b == returning => 1,
                _ => random.nextInt(3),
              };
          i++
        )
          fresh(),
      ],
  ];
  return MirFunction(
    _self,
    signature: const CallSignature(returnsReference: true),
    [
      for (var b = 0; b < count; b++)
        if (b == returning)
          BasicBlock(
            BlockId(b),
            parameters[b],
            const [],
            Return(parameters[b][0]),
          )
        else
          _constructingBlock(random, b, field, parameters, returning, fresh),
    ],
  );
}

/// Block [b] of [_constructing].
BasicBlock<MirOp> _constructingBlock(
  Random random,
  int b,
  int field,
  List<List<ValueId>> parameters,
  int? returning,
  ValueId Function() fresh,
) {
  final count = parameters.length, arity = parameters.first.length;
  final values = [...parameters[b]];
  final definitions = <(ValueId, MirOp)>[];
  ValueId pick() => values[random.nextInt(values.length)];
  ValueId define(MirOp op, {bool named = true}) {
    final value = fresh();
    definitions.add((value, op));
    if (named) values.add(value);
    return value;
  }

  define(random.nextBool() ? IntLiteral(random.nextInt(9)) : NullLiteral());
  for (var d = random.nextInt(3); d > 0; d--) {
    define(switch (random.nextInt(7)) {
      0 || 1 => IntAdd(pick(), pick()),
      2 || 3 => ReadField(pick(), random.nextInt(3)),
      4 => NewInstance(0, 1),
      _ => StaticCall(_outside, [pick()]),
    });
  }
  Edge edge() {
    final to = random.nextInt(count);
    return Edge(BlockId(to), [
      for (var i = 0; i < parameters[to].length; i++) pick(),
    ]);
  }

  if (random.nextInt(3) != 0) {
    return BasicBlock(BlockId(b), parameters[b], definitions, switch (random
        .nextInt(3)) {
      0 => Return(pick()),
      1 => Jump(edge()),
      _ => Branch(pick(), edge(), edge()),
    });
  }
  final call = define(
    StaticCall(_self, [for (var i = 0; i < arity; i++) pick()]),
  );
  final made = define(NewInstance(1, 3, storage: .heap), named: false);
  void write(int at, ValueId value) =>
      define(WriteField(made, at, value, reference: true), named: false);
  void others() {
    for (var w = random.nextInt(3); w > 0; w--) {
      if (random.nextInt(4) == 0) {
        define(random.nextBool() ? NullLiteral() : IntLiteral(1), named: false);
      } else {
        write(random.nextInt(3), values[random.nextInt(values.length - 1)]);
      }
    }
  }

  others();
  write(field, call);
  others();
  return BasicBlock(
    BlockId(b),
    parameters[b],
    definitions,
    returning != null && random.nextBool()
        ? Jump(Edge(BlockId(returning), [made]))
        : Return(made),
  );
}

final _kinds = <String, int>{};

/// [body] as a Lean function, in which a call of [body] itself is a `call`,
/// storage in the frame is `frame`, a store of a reference is `write`, so that
/// a link written without its barrier is refused, and an operation that the
/// models do not name is `other`, numbered by its kind.
String _mir(MirFunction body) {
  String values(Iterable<ValueId> vs) =>
      '[${vs.map((v) => v.index).join(', ')}]';
  String op(MirOp op) => switch (op) {
    IntLiteral(:final value) => '(.lit ${BigInt.from(value).toUnsigned(64)})',
    NullLiteral() => '(.lit 0)',
    IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
    StaticCall(:final target, :final arguments)
        when target == body.declaration =>
      '(.call ${values(arguments)})',
    NewInstance(storage: != .heap) ||
    NewCells() ||
    ConstructRecord() => '(.frame ${values(mirInputs(op))})',
    NewInstance(:final classTag, :final fields, :final storage) =>
      '(.new ${_kinds.putIfAbsent('new $classTag $fields $storage', () => _kinds.length)})',
    WriteField(:final receiver, :final field, :final value, reference: true) =>
      '(.write ${receiver.index} $field ${value.index})',
    ReadField(:final receiver, :final field) =>
      '(.read ${receiver.index} $field)',
    _ =>
      '(.other ${_kinds.putIfAbsent(op is StaticCall ? 'call ${op.target}' : '${op.runtimeType}', () => _kinds.length)} ${values(mirInputs(op))})',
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

part of 'formal.dart';

/// Check the direct writer and the same call through a function that
/// may return a different result.
void _checkVoidExits(StringBuffer out, MirFunction direct) {
  const v = ValueId.new;
  const name = (library: 'test', name: 'write');
  final writer = _lineWriter(name);
  final display = _redirectLine(direct, name);
  final atoms = <MirOp, int>{};
  String encode(MirOp op) {
    if (op is NullLiteral) return '(.lit 0)';
    final tag = switch (op) {
      StaticCall(target: commandError) => 0,
      StaticCall(target: decimalLine) => 1,
      StaticCall(target: consoleLine) => 2,
      StaticCall(:final target) when target == name => 3,
      _ => atoms.putIfAbsent(op, () => 4 + atoms.length),
    };
    return '(.other $tag ${_values(mirInputs(op))})';
  }

  String dump(MirFunction f) => _leanBlocks(f, encode);
  final result = forwardVoidExits(
    [direct],
    returnsNull: const {decimalLine, consoleLine},
    terminates: commandError,
  ).values.single;
  out.writeln(
    'example : voidExits.accepts ${dump(direct)} ${dump(result)} [] = true := by decide +kernel',
  );
  final first = writer.blocks.single;
  final call = first.definitions.first;
  final split = writer.withBlocks([
    BasicBlock(first.id, first.parameters, [call], Jump(Edge(BlockId(1)))),
    BasicBlock(BlockId(1), [], first.definitions.skip(1), first.end),
  ]);
  final different = writer.withBlocks([
    BasicBlock(first.id, first.parameters, [call], Return(v(0))),
  ]);
  for (final w in [writer, split, different]) {
    final [actual, sink] = forwardVoidExits(
      [display, w],
      returnsNull: const {decimalLine, consoleLine},
      terminates: commandError,
    ).values.toList();
    for (final body in [w, sink, display, actual]) {
      verifyMir(body, .functionOptimization, {
        decimalLine: 1,
        name: 1,
        parseArgument: 2,
        commandError: 1,
      });
    }
    final before = dump(display);
    final after = dump(actual);
    final source = dump(w);
    final dest = dump(sink);
    final change = w != different;
    if (change != (before != after) || change != (source != dest)) {
      throw StateError('Unexpected void exit selection.');
    }
    out.writeln(
      'example : voidExits.accepts $before $after $source = true := by decide +kernel',
    );
    out.writeln(
      'example : voidExits.accepts $source $dest [] = true := by decide +kernel',
    );
    if (!change) continue;
    out.writeln(
      'example : voidExits.accepts $before $after ${dump(different)} = false := by decide +kernel',
    );
    _voidTransfer(out, sink);
  }
  _invalidExits(out, writer, split, dump);
}

MirFunction _redirectLine(MirFunction direct, Declaration name) =>
    _edit(direct, (def) {
      final (id, op) = def;
      return [
        if (op case StaticCall(target: decimalLine, :final arguments))
          (id, StaticCall(name, arguments))
        else
          def,
      ];
    });

MirFunction _lineWriter(Declaration name) {
  const v = ValueId.new;
  return MirFunction(name, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [
        (v(1), StaticCall(decimalLine, [v(0)])),
        (v(2), NullLiteral()),
      ],
      Return(v(2)),
    ),
  ]);
}

void _invalidExits(
  StringBuffer out,
  MirFunction writer,
  MirFunction split,
  String Function(MirFunction) dump,
) {
  const v = ValueId.new;
  final enter = writer.blocks.single;
  final call = enter.definitions.first;
  final lateWrite = (v(4), StaticCall(consoleLine, [v(0)]));
  MirFunction exit(List<(ValueId, MirOp)> ops, ValueId result) =>
      writer.withBlocks([
        BasicBlock(enter.id, enter.parameters, ops, Return(result)),
      ]);
  final next = exit([call], v(1));
  final changed = (v(1), StaticCall(decimalLine, [v(3)]));
  for (final (f, g) in [
    (writer, exit([call], v(0))),
    (split, exit([], v(0))),
    (writer, exit([changed], v(1))),
    (exit([call, lateWrite, enter.definitions.last], v(2)), next),
    (
      exit([lateWrite, call, enter.definitions.last], v(2)),
      exit([call, lateWrite], v(1)),
    ),
    (exit([call, (v(2), IntLiteral(1))], v(2)), next),
    (split, split.withBlocks([split.blocks.first])),
  ]) {
    out.writeln(
      'example : voidExits.accepts ${dump(f)} ${dump(g)} [] = false := by decide +kernel',
    );
  }
}

void _voidTransfer(StringBuffer out, MirFunction sink) {
  final lir = sink.lower();
  verifyLir(lir, {decimalLine: 1});
  for (final target in Target.values) {
    final a64 = target != Target.linuxX64;
    final code = (a64 ? arm.compileFunction : compileFunction)(
      lir,
      'sink',
      (d) => d.name,
    );
    final ref = code.relocations.single;
    if (ref.symbol != decimalLine.name ||
        ref.kind != (a64 ? RelocationKind.call26 : RelocationKind.call32)) {
      throw StateError('Wrong writer transfer.');
    }
    final claim = 'voidExits.transfer $a64 ${ref.offset}';
    final wrong = code.code.toList();
    wrong[a64 ? 3 : 0] = a64 ? 0x94 : 0xe8;
    out.writeln('example : $claim ${code.code} = true := by decide +kernel');
    out.writeln('example : $claim $wrong = false := by decide +kernel');
  }
}

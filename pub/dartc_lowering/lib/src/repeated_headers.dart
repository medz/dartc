part of '../dartc_lowering.dart';

/// A loop whose header only computes words and enters a block that only
/// tests one of its references for null, which then enters the body, repeats
/// the header at the end of the body. Each trip then decides whether to
/// leave before it tests the reference it loaded, so a predicted walk
/// guards only the edge that continues, and a counted walk leaves its last
/// trip by its count. The null test and the body take what they read from
/// the header as parameters, and what code after the loop reads from it
/// passes through the exit, which only the header and the test enter.
/// Afterwards only code before the loop enters the header, so it no longer
/// matches and the search ends.
MirFunction _repeatHeaders(MirFunction f) {
  final blocks = f.indexBlocks();
  for (final header in f.blocks) {
    if (_repeated(f, blocks, header) case final rewritten?) {
      return _repeatHeaders(rewritten);
    }
  }
  return f;
}

MirFunction? _repeated(
  MirFunction f,
  Map<BlockId, BasicBlock<MirOp>> blocks,
  BasicBlock<MirOp> header,
) {
  if (header.end case Branch(:final yes, :final no)
      when header.definitions.every((d) => _pureWord(d.$2))) {
    for (final (into, exit) in [(yes, no), (no, yes)]) {
      final test = blocks[into.block]!;
      if (into.arguments.isNotEmpty || test.parameters.isNotEmpty) continue;
      if (_nullTest(test) case (final p, final leaves, final enter)
          when header.parameters.contains(p) && _sameEdge(leaves, exit)) {
        final body = blocks[enter.block]!;
        final at = header.parameters.indexOf(p);
        if (body.end case Jump(edge: Edge(:final block, :final arguments))
            when block == header.id &&
                body.id != header.id &&
                body.id != test.id &&
                _loads(body, arguments[at], p) &&
                _closed(f, header, test, body, exit)) {
          return _repeat(f, header, test, body, exit, enter);
        }
      }
    }
  }
  return null;
}

/// Whether [body] defines [value] by reading a reference field of [p].
bool _loads(BasicBlock<MirOp> body, ValueId value, ValueId p) =>
    body.definitions.any(
      (d) => switch (d) {
        (final id, ReadField(:final receiver, reference: true)) =>
          id == value && receiver == p,
        _ => false,
      },
    );

/// The test is entered only from the header, the body only from the test
/// and the exit only from both, and nothing outside the loop reads what
/// the test or the body defines.
bool _closed(
  MirFunction f,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> test,
  BasicBlock<MirOp> body,
  Edge exit,
) {
  final loop = {header.id, test.id, body.id};
  if (loop.contains(exit.block)) return false;
  final inner = {
    for (final b in [test, body]) ...[
      ...b.parameters,
      for (final (v, _) in b.definitions) v,
    ],
  };
  for (final b in f.blocks) {
    for (final e in b.end.edges) {
      if (e.block == test.id && b.id != header.id ||
          e.block == body.id && b.id != test.id ||
          e.block == exit.block && b.id != header.id && b.id != test.id) {
        return false;
      }
    }
    if (!loop.contains(b.id) && _reads(b).any(inner.contains)) return false;
  }
  return true;
}

Iterable<ValueId> _reads(BasicBlock<MirOp> b) => [
  for (final (_, op) in b.definitions) ...mirInputs(op),
  ...b.end.inputs,
];

MirFunction _repeat(
  MirFunction f,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> test,
  BasicBlock<MirOp> body,
  Edge exit,
  Edge enter,
) => _Repetition(f, header, test, body, exit, enter).rewritten();

final class _Repetition(
  final MirFunction f,
  final BasicBlock<MirOp> header,
  final BasicBlock<MirOp> test,
  final BasicBlock<MirOp> body,
  final Edge exit,
  final Edge enter,
) {
  late var _next = f.valueLimit;

  /// What the header gives the rest of the function.
  late final List<ValueId> values = () {
    final read = {
      for (final b in f.blocks)
        if (b.id != header.id) ..._reads(b),
    };
    return [
      for (final v in [
        ...header.parameters,
        ...header.definitions.map((d) => d.$1),
      ])
        if (read.contains(v)) v,
    ];
  }();

  /// What code after the loop reads from the header.
  late final List<ValueId> after = () {
    final loop = {header.id, test.id, body.id};
    final outside = {
      for (final b in f.blocks)
        if (!loop.contains(b.id)) ..._reads(b),
    };
    return [
      for (final v in values)
        if (outside.contains(v)) v,
    ];
  }();

  late final tested = _copies(values), walked = _copies(values);
  late final passed = _copies(after);

  ValueId _fresh() => ValueId(_next++);

  Map<ValueId, ValueId> _copies(Iterable<ValueId> of) => {
    for (final v in of) v: _fresh(),
  };

  static ValueId Function(ValueId) _through(Map<ValueId, ValueId> map) =>
      (v) => map[v] ?? v;

  Edge _leave(ValueId Function(ValueId) map) =>
      Edge(exit.block, [...exit.arguments, ...after].map(map).toList());

  /// The header's end, reading the header's values through [map].
  Transfer _headerEnd(ValueId Function(ValueId) map) {
    final Branch(:condition, :yes) = header.end as Branch;
    final into = Edge(test.id, values.map(map).toList());
    return yes.block == test.id
        ? Branch(map(condition), into, _leave(map))
        : Branch(map(condition), _leave(map), into);
  }

  BasicBlock<MirOp> _mapped(
    BasicBlock<MirOp> b,
    List<ValueId> parameters,
    ValueId Function(ValueId) map, {
    List<(ValueId, MirOp)> more = const [],
    required Transfer end,
  }) => BasicBlock(
    b.id,
    parameters,
    [
      for (final (id, op) in b.definitions) (id, mapMirInputs(op, map)),
      ...more,
    ],
    end,
    cold: b.cold,
  );

  MirFunction rewritten() {
    final inTest = _through(tested), inBody = _through(walked);
    final atExit = _through(passed);
    // The body ends as the header does, from what it passes back.
    final Jump(edge: back) = body.end as Jump;
    final again = {
      for (final (i, v) in header.parameters.indexed)
        v: inBody(back.arguments[i]),
    };
    final repeated = [
      for (final (id, op) in header.definitions)
        (again[id] = _fresh(), mapMirInputs(op, _through(again))),
    ];
    final Branch(:condition, :yes) = test.end as Branch;
    final toBody = Edge(body.id, [
      ...enter.arguments.map(inTest),
      ...tested.values,
    ]);
    final leaving = _leave(inTest);
    return f.withBlocks([
      for (final b in f.blocks)
        if (b.id == header.id)
          _mapped(b, b.parameters, (v) => v, end: _headerEnd((v) => v))
        else if (b.id == test.id)
          _mapped(
            b,
            tested.values.toList(),
            inTest,
            end: yes.block == body.id
                ? Branch(condition, toBody, leaving)
                : Branch(condition, leaving, toBody),
          )
        else if (b.id == body.id)
          _mapped(
            b,
            [...b.parameters, ...walked.values],
            inBody,
            more: repeated,
            end: _headerEnd(_through(again)),
          )
        else
          _mapped(
            b,
            [...b.parameters, if (b.id == exit.block) ...passed.values],
            atExit,
            end: mapTransfer(b.end, atExit, (b) => b),
          ),
    ]);
  }
}

/// The reference a block only tests for null, with the edge it takes when
/// that reference is null and the other edge.
(ValueId, Edge, Edge)? _nullTest(BasicBlock<MirOp> block) {
  final ops = {for (final (id, op) in block.definitions) id: op};
  if (!ops.values.every(_pureWord)) return null;
  if (block.end case Branch(:final condition, :final yes, :final no)) {
    if (ops[condition] case IsNull(:final value)) return (value, yes, no);
    if (ops[condition] case WordEquals(:final left, :final right)) {
      if ((ops[left], ops[right]) case (
        IsNull(:final value),
        IntLiteral(value: 0),
      )) {
        return (value, no, yes);
      }
    }
  }
  return null;
}

bool _sameEdge(Edge a, Edge b) =>
    a.block == b.block &&
    a.arguments.length == b.arguments.length &&
    [for (final (i, v) in a.arguments.indexed) v == b.arguments[i]]
        .every((same) => same);

/// Computes a word without an effect or a failure.
bool _pureWord(MirOp op) =>
    op is IntLiteral ||
    op is NullLiteral ||
    op is IsNull ||
    op is WordEquals ||
    op is IntLess ||
    op is IntAdd ||
    op is IntSubtract;

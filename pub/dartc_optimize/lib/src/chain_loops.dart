part of '../dartc_optimize.dart';

/// A counted loop that links each new instance to the one made before it
/// builds a chain: `for (var i = 1; i <= n; i++) head = Node(i, head)`
/// leaves the same last instance in `head`. The chain is built at most
/// once and leaves as the loop would, with `n + 1`, the count the loop
/// exits with. That sum cannot wrap, since a chain of the largest length
/// is never allocated, so the header's test would fail and need not run.
/// A new block joins both exits and gives later uses the final values.
/// Each rewrite removes a loop, so the search ends.
MirFunction _chainLoops(MirFunction body) {
  final graph = _LoopGraph(body);
  for (final header in body.blocks) {
    // The header's last test is not run, so nothing later may read it.
    if (_chainStepOf(graph, header) case final step?
        when !_later(body, header, step).any(step.tested.contains)) {
      return _chainLoops(_joined(body, header, step));
    }
  }
  return body;
}

typedef _ChainStep = ({
  BlockId entry,
  List<ValueId> initial,
  BasicBlock<MirOp> body,
  ValueId made,
  ValueId bump,
  ValueId one,
  NewChain chain,
  List<ValueId> tested,
});

/// The values that code after the loop reads.
Set<ValueId> _later(MirFunction f, BasicBlock<MirOp> header, _ChainStep step) =>
    {
      for (final b in f.blocks)
        if (b.id != header.id && b.id != step.body.id) ...[
          for (final (_, op) in b.definitions) ...op.inputs,
          for (final e in b.end.edges) ...e.arguments,
          if (b.end case Branch(:final condition)) condition,
          if (b.end case Return(:final value)) value,
        ],
      ...(header.end as Branch).no.arguments,
    };

MirFunction _joined(MirFunction f, BasicBlock<MirOp> header, _ChainStep step) {
  final [i, head] = header.parameters;
  final Branch(:condition, :yes, no: exit) = header.end as Branch;
  final join = BlockId(f.blockLimit);
  // The count is carried only where something after the loop reads it.
  final counted = _later(f, header, step).contains(i);
  final i2 = ValueId(f.valueLimit), head2 = ValueId(f.valueLimit + 1);
  final renamed = {i: i2, head: head2};
  ValueId use(ValueId v) => renamed[v] ?? v;
  // Only the entry reaches the header now, so its parameters are what the
  // entry passes.
  final [first, none] = step.initial;
  final initial = {i: first, head: none};
  ValueId start(ValueId v) => initial[v] ?? v;
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in f.blocks) {
    if (b.id == step.entry) {
      blocks.add(b.changed(end: Jump(Edge(header.id, const []))));
    } else if (b.id == header.id) {
      blocks.add(
        b.changed(
          parameters: const [],
          definitions: [
            for (final (id, op) in b.definitions) (id, op.withInputs(start)),
          ],
          end: Branch(condition, yes, Edge(join, [if (counted) first, none])),
        ),
      );
    } else if (b.id == step.body.id) {
      final leave = Jump(Edge(exit.block, exit.arguments.map(use).toList()));
      blocks
        ..add(
          BasicBlock(b.id, const [], [
            (step.made, step.chain),
            if (counted) ...[
              (step.one, IntLiteral(1)),
              (step.bump, IntAdd(step.chain.length, step.one)),
            ],
          ], Jump(Edge(join, [if (counted) step.bump, step.made]))),
        )
        ..add(BasicBlock(join, [if (counted) i2, head2], const [], leave));
    } else {
      blocks.add(b.reading(use));
    }
  }
  return f.withBlocks(blocks);
}

_ChainStep? _chainStepOf(_LoopGraph graph, BasicBlock<MirOp> header) {
  final ops = graph.ops;
  if ((header.parameters, header.end, graph.incoming[header.id])
      case (
        [final i, final head],
        Branch(:final condition, yes: Edge(block: final at, arguments: [])),
        [
          BasicBlock(
            id: final entry,
            end: Jump(edge: Edge(arguments: [final first, final none])),
          ),
          final body,
        ],
      )
      when body.id == at &&
          graph.incoming[at]?.length == 1 &&
          ops[first] is IntLiteral &&
          (ops[first] as IntLiteral).value == 1 &&
          ops[none] is NullLiteral) {
    if ((ops[condition], body.end)
        case (
          WordEquals(left: final less, right: final zero),
          Jump(edge: Edge(:final block, arguments: [final bump, final made])),
        )
        when block == header.id &&
            ops[zero] is IntLiteral &&
            (ops[zero] as IntLiteral).value == 0) {
      if ((ops[less], ops[bump])
          case (
            IntLess(left: final n, right: final right),
            IntAdd(left: final from, right: final one),
          )
          when right == i &&
              from == i &&
              header.definitions.every(
                (d) => d.$1 == less || d.$1 == condition || d.$1 == zero,
              ) &&
              !header.parameters.contains(n) &&
              ![
                ...header.definitions,
                ...body.definitions,
              ].any((d) => d.$1 == n)) {
        final chain = _linkedChain(body, made, i, head, one, n);
        if (chain == null) return null;
        return (
          entry: entry,
          initial: [first, none],
          body: body,
          made: made,
          bump: bump,
          one: one,
          chain: chain,
          tested: [less, condition],
        );
      }
    }
  }
  return null;
}

/// The chain of [n] instances like [made], when the body only makes it,
/// writes its fields and advances the count by [one].
NewChain? _linkedChain(
  BasicBlock<MirOp> body,
  ValueId made,
  ValueId i,
  ValueId head,
  ValueId one,
  ValueId n,
) {
  final node = _ChainNode(made, i);
  for (final (id, op) in body.definitions) {
    final counts = op is IntAdd && node.constants[one] == 1;
    if (!counts && !node.takes(id, op, rest: head)) return null;
  }
  // The body runs only after the header found `1 <= n`.
  return node.chain(n, nonEmpty: true);
}

/// What a block writes into the instance [made] of a chain, where it has
/// [index].
final class _ChainNode(final ValueId made, final ValueId index) {
  final constants = <ValueId, int>{};
  int? _tag, _link;
  late final List<int?> _words;

  /// Whether the definition of [id] is a constant, makes the instance or
  /// writes a field: once the [rest] of the chain, else its index or a constant.
  bool takes(ValueId id, MirOp op, {required ValueId? rest}) {
    switch (op) {
      case IntLiteral(:final value):
        constants[id] = value;
      case NullLiteral():
        constants[id] = 0;
      case NewInstance(
            :final classTag?,
            :final fields,
            storage: != InstanceStorage.frame,
          )
          when id == made:
        _tag = classTag;
        _words = List.filled(fields, 0);
      case WriteField(
            :final receiver,
            :final field,
            :final value,
            :final reference,
          )
          when receiver == made && _tag != null && field != _link:
        if (value == rest && reference && _link == null) {
          _link = field;
        } else if (value == index && !reference) {
          _words[field] = null;
        } else if (constants[value] case final word?
            when !reference || word == 0) {
          _words[field] = word;
        } else {
          return false;
        }
      default:
        return false;
    }
    return true;
  }

  /// The chain of [length] such instances, if they are linked.
  NewChain? chain(ValueId length, {bool nonEmpty = false}) =>
      switch ((_tag, _link)) {
        (final tag?, final link?) => NewChain(
          length,
          tag,
          link,
          _words,
          nonEmpty: nonEmpty,
        ),
        _ => null,
      };
}

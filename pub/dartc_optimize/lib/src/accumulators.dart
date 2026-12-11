part of '../dartc_optimize.dart';

/// Turns a function whose calls to itself are only returned after adding a
/// value computed before the call into a loop. Every block carries the sum
/// of those values so far, a recursive return jumps back to the body's first
/// block with the sum grown, and any other return adds the sum. Effects keep
/// their order, and a wrapped sum is associative and commutative, so the
/// result is the same; the loop only takes less stack.
MirFunction accumulateSums(MirFunction body) {
  final recursive = _recursiveSums(body);
  if (recursive == null) return body;
  var next = body.valueLimit;
  ValueId fresh() => ValueId(next++);
  final first = body.blocks.first.id;
  Edge carry(Edge edge, ValueId sum) =>
      Edge(edge.block, [...edge.arguments, sum]);
  final entry = BlockId(
    body.blocks.map((b) => b.id.index).reduce((a, b) => a > b ? a : b) + 1,
  );
  final parameters = [for (final _ in body.parameters) fresh()];
  final zero = fresh();
  return body.withBlocks([
    BasicBlock(entry, parameters, [
      (zero, IntLiteral(0)),
    ], Jump(Edge(first, [...parameters, zero]))),
    for (final block in body.blocks)
      () {
        final sum = fresh();
        final definitions = [...block.definitions];
        final Transfer end;
        if (recursive[block.id] case (final added, final arguments)) {
          definitions.length -= 2;
          final grown = fresh();
          definitions.add((grown, IntAdd(sum, added)));
          end = Jump(Edge(first, [...arguments, grown]));
        } else {
          end = switch (block.end) {
            Return(:final value) => () {
              final total = fresh();
              definitions.add((total, IntAdd(sum, value)));
              return Return(total);
            }(),
            Jump(:final edge) => Jump(carry(edge, sum)),
            Branch(:final condition, :final yes, :final no) => Branch(
              condition,
              carry(yes, sum),
              carry(no, sum),
            ),
          };
        }
        return BasicBlock(
          block.id,
          [...block.parameters, sum],
          definitions,
          end,
        );
      }(),
  ]);
}

/// Whether the function makes storage in its frame. A loop runs every
/// iteration in one frame, so storage an argument names would be made again
/// while the next iteration still reads it.
bool _makesFrameStorage(MirFunction body) => body.blocks.any(
  (block) => block.definitions.any(
    (d) => switch (d.$2) {
      NewInstance(:final storage) => storage != .heap,
      NewCells() || ConstructRecord() => true,
      _ => false,
    },
  ),
);

/// The blocks that return the sum of a value and a call to the function
/// itself, with that value and the call's arguments, or null unless every
/// call to itself is one of them. A block returns a value directly or by
/// passing it to a block that only returns its parameter.
Map<BlockId, (ValueId, List<ValueId>)>? _recursiveSums(MirFunction body) {
  if (body.signature.carriesRecords || _makesFrameStorage(body)) return null;
  final self = body.declaration;
  final returning = {
    for (final block in body.blocks)
      if ((block.definitions, block.parameters, block.end)
          case ([], [final parameter], Return(:final value))
          when value == parameter)
        block.id,
  };
  final uses = <ValueId, int>{};
  void use(ValueId value) => uses[value] = (uses[value] ?? 0) + 1;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      mirInputs(op).forEach(use);
    }
    if (block.end case Return(:final value)) use(value);
    if (block.end case Branch(:final condition)) use(condition);
    for (final edge in block.end.edges) {
      edge.arguments.forEach(use);
    }
  }
  final recursive = <BlockId, (ValueId, List<ValueId>)>{};
  var calls = 0;
  for (final block in body.blocks) {
    final definitions = block.definitions;
    calls += definitions
        .where((d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == self)
        .length;
    if (definitions.length < 2) continue;
    final (call, callOp) = definitions[definitions.length - 2];
    final (sum, sumOp) = definitions.last;
    final returned = switch (block.end) {
      Return(:final value) => value,
      Jump(edge: Edge(:final block, arguments: [final value]))
          when returning.contains(block) =>
        value,
      _ => null,
    };
    if ((callOp, sumOp)
        case (
          StaticCall(:final target, :final arguments),
          IntAdd(:final left, :final right),
        )
        when target == self && returned == sum && uses[call] == 1) {
      if (left != right) {
        recursive[block.id] = (left == call ? right : left, arguments);
      }
    }
  }
  return recursive.isEmpty || calls != recursive.length ? null : recursive;
}

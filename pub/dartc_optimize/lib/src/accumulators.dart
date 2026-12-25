part of '../dartc_optimize.dart';

/// Accumulate the addend of a returned recursive call before its back
/// edge. Addition wraps and is associative, so the order of effects is
/// unchanged. Unless [some] calls may stay, recursion must end altogether.
MirFunction _accumulateSums(MirFunction body, {bool some = false}) {
  final recursive = _recursiveSums(body, some: some);
  if (recursive == null) return body;
  var next = body.valueLimit;
  ValueId fresh() => ValueId(next++);
  final first = body.blocks.first.id;
  Edge carry(Edge edge, ValueId sum) =>
      Edge(edge.block, [...edge.arguments, sum]);
  final entry = BlockId(body.blockLimit);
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
            final other => other.mapEdges((edge) => carry(edge, sum)),
          };
        }
        return block.changed(
          parameters: [...block.parameters, sum],
          definitions: definitions,
          end: end,
        );
      }(),
  ]);
}

/// Whether the function makes storage in its frame. A loop runs every
/// iteration in one frame, so storage an argument names would be made again
/// while the next iteration still reads it. A record is only its words.
bool _makesFrameStorage(MirFunction body) => body.blocks.any(
  (block) => block.definitions.any(
    (d) => switch (d.$2) {
      ConstructRecord() || StaticCall() || Invoke() => false,
      final op => op.effects.result == .frame,
    },
  ),
);

/// The blocks that return the sum of a value and a call to the function
/// itself, with that value and the call's arguments. A block returns directly or by
/// passing it to a block that only returns its parameter.
Map<BlockId, (ValueId, List<ValueId>)>? _recursiveSums(
  MirFunction body, {
  required bool some,
}) {
  final self = body.declaration;
  if (!body.blocks.any(
        (b) => b.definitions.any(
          (d) => switch (d.$2) {
            StaticCall(:final target) => target == self,
            _ => false,
          },
        ),
      ) ||
      body.signature.returnsLanes ||
      _makesFrameStorage(body)) {
    return null;
  }
  final returning = _Returns(body);
  final uses = <ValueId, int>{};
  void use(ValueId value) => uses[value] = (uses[value] ?? 0) + 1;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      op.inputs.forEach(use);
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
    for (final (_, op) in definitions) {
      if (op is StaticCall && op.target == self) calls++;
    }
    if (definitions.length < 2) continue;
    final (call, callOp) = definitions[definitions.length - 2];
    final (sum, sumOp) = definitions.last;
    final returned = returning.value(block.end);
    if ((callOp, sumOp)
        case (
          StaticCall(:final target, :final arguments),
          IntAdd(:final left, :final right),
        )
        when target == self && returned == sum && uses[call] == 1) {
      if (left != right && (left == call || right == call)) {
        recursive[block.id] = (left == call ? right : left, arguments);
      }
    }
  }
  return recursive.isEmpty || !some && calls != recursive.length
      ? null
      : recursive;
}

/// Every call to the function itself whose result it returns becomes a jump,
/// which keeps the frame. Other calls to itself stay. No address borrowed
/// from this frame may survive its reuse.
MirFunction _walkTails(MirFunction body) {
  final first = body.blocks.first;
  Transfer? again(BasicBlock<MirOp> b) =>
      switch ((b.definitions.lastOrNull, b.end)) {
        (
          (final id, StaticCall(:final target, :final arguments)),
          Return(:final value),
        )
            when id == value && target == body.declaration =>
          Jump(Edge(first.id, arguments)),
        _ => null,
      };
  if (!body.blocks.any((b) => again(b) != null) || _makesFrameStorage(body)) {
    return body;
  }
  var next = body.valueLimit;
  final args = [for (final _ in first.parameters) ValueId(next++)];
  return body.withBlocks([
    BasicBlock(BlockId(body.blockLimit), args, [], Jump(Edge(first.id, args))),
    for (final b in body.blocks)
      if (again(b) case final end?)
        b.changed(
          definitions: b.definitions.take(b.definitions.length - 1),
          end: end,
        )
      else
        b,
  ]);
}

part of '../dartc_optimize.dart';

/// Accumulate the addend of a returned recursive call before its back
/// edge. Only eliminate recursion when every self call has this form.
/// Addition wraps and is associative, so the order of effects is unchanged.
MirFunction accumulateSums(MirFunction body) {
  final recursive = _recursiveSums(body);
  if (recursive == null) return body;
  var next = body.valueLimit;
  ValueId fresh() => ValueId(next++);
  final first = body.blocks.first.id;
  Edge carry(Edge edge, ValueId sum) =>
      Edge(edge.block, [...edge.arguments, sum]);
  final entry = _loopEntry(body);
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
      NewCells() || ConstructRecord() || IntToString() || IntegerText() => true,
      _ => false,
    },
  ),
);

/// The blocks that return the sum of a value and a call to the function
/// itself, with that value and the call's arguments. A block returns directly or by
/// passing it to a block that only returns its parameter.
Map<BlockId, (ValueId, List<ValueId>)>? _recursiveSums(MirFunction body) {
  if (body.signature.carriesRecords || _makesFrameStorage(body)) return null;
  final self = body.declaration;
  final returning = _Returns(body);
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
  return recursive.isEmpty || calls != recursive.length ? null : recursive;
}

/// Make the next receiver explicit on the back edge of a traversal.
/// A borrowed address from this frame cannot survive its reuse.
MirFunction _walkTails(MirFunction body) {
  final first = body.blocks.first;
  if (body.signature.references.isEmpty ||
      body.signature.carriesRecords ||
      first.end is! Branch) {
    return body;
  }
  final ends = <BlockId, BasicBlock<MirOp>>{};
  for (final b in body.blocks) {
    final defs = b.definitions;
    for (final (id, op) in defs) {
      if (op is! StaticCall || op.target != body.declaration) continue;
      final end = b.end;
      if (defs.last.$1 != id || end is! Return || end.value != id) return body;
      final args = op.arguments;
      final links = {
        for (final (value, op) in defs)
          if (op case ReadField(reference: true)) value,
      };
      if (!args.any(links.contains)) return body;
      ends[b.id] = BasicBlock(
        b.id,
        b.parameters,
        defs.take(defs.length - 1),
        Jump(Edge(first.id, args)),
        cold: b.cold,
      );
    }
  }
  if (ends.isEmpty || _makesFrameStorage(body)) return body;
  var next = body.valueLimit;
  final args = [for (final _ in first.parameters) ValueId(next++)];
  return body.withBlocks([
    BasicBlock(_loopEntry(body), args, [], Jump(Edge(first.id, args))),
    for (final b in body.blocks) ends[b.id] ?? b,
  ]);
}

BlockId _loopEntry(MirFunction body) => BlockId(
  body.blocks.map((b) => b.id.index).reduce((a, b) => a > b ? a : b) + 1,
);

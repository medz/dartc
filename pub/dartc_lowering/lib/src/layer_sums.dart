part of '../dartc_lowering.dart';

/// A read-only sum over a complete tree. The source must add the
/// contribution of every child exactly once, in any order.
final class _LayerSum(final int arity, final int leaf, final int inner) {
  static _LayerSum? recognize(MirFunction body, _Layers shape) {
    if (body.parameters.length != 1 ||
        body.signature.returnsReference ||
        body.signature.returnsDouble ||
        body.signature.carriesRecords ||
        body.signature.references.isEmpty) {
      return null;
    }
    final root = body.parameters.single;
    final blocks = {for (final b in body.blocks) b.id: b};
    final reads = <ValueId, int>{};
    final seen = <BlockId>{};
    var current = body.blocks.first;
    BasicBlock<MirOp>? base;
    // The first missing child takes the leaf arm. All fields are
    // either null together or non-null together.
    while (current.end is Branch) {
      final Branch(:condition, :yes, :no) = current.end as Branch;
      if (!seen.add(current.id) ||
          yes.arguments.isNotEmpty ||
          no.arguments.isNotEmpty ||
          base != null && base.id != yes.block) {
        return null;
      }
      base = blocks[yes.block]!;
      var tested = false;
      for (final (id, op) in current.definitions) {
        switch (op) {
          case ReadField(:final receiver, :final field, reference: true)
              when receiver == root && field >= 0 && field < shape.fields:
            reads[id] = field;
          case IsNull(:final value)
              when id == condition && reads.containsKey(value):
            tested = true;
          default:
            return null;
        }
      }
      if (!tested) return null;
      current = blocks[no.block]!;
    }
    if (base == null) return null;
    final zero = _total(body.declaration, base, blocks, reads, 0);
    final step = _total(body.declaration, current, blocks, reads, shape.fields);
    if (zero == null || step == null) return null;
    return _LayerSum(shape.fields, zero, step);
  }

  static int? _total(
    Declaration self,
    BasicBlock<MirOp> block,
    Map<BlockId, BasicBlock<MirOp>> blocks,
    Map<ValueId, int> reads,
    int needed,
  ) {
    final returned = _armResult(block, blocks);
    if (returned == null) return null;
    final fields = <int>{};
    final terms = <ValueId>{};
    var total = 0;
    for (final (id, op) in block.definitions) {
      switch (op) {
        case IntLiteral(:final value):
          total += value;
        case StaticCall(:final target, arguments: [final v])
            when target == self &&
                reads.containsKey(v) &&
                fields.add(reads[v]!):
          break;
        case IntAdd(:final left, :final right)
            when terms.remove(left) && terms.remove(right):
          break;
        default:
          return null;
      }
      terms.add(id);
    }
    return terms.singleOrNull == returned && fields.length == needed
        ? total
        : null;
  }

  // All children have the same height and the same sum. Start with
  // the leaf value and apply the parent rule once per non-null edge.
  LirFunction build(MirFunction body) {
    final f = WordBuilder(body.declaration);
    final entry = f.block(1),
        scan = f.block(2),
        step = f.block(),
        done = f.block();
    entry.end = Jump(scan.edge([entry.parameters.single, entry.number(leaf)]));
    final [node, sum] = scan.parameters;
    final child = scan.add(LoadReference(node, heapFormat.offsetOf(0)));
    scan.end = Branch(child, step.edge(), done.edge());
    final all = step.add(MulI64(sum, step.number(arity)));
    step.end = Jump(
      scan.edge([child, inner == 0 ? all : step.offset(all, inner)]),
    );
    done.end = Return(sum);
    return f.finish(signature: body.signature);
  }
}

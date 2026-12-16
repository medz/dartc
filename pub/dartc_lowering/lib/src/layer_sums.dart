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
    final blocks = body.indexBlocks();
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
}

extension on _Lowering {
  // All children have the same height and the same sum. Start at the
  // leaf value and apply the parent rule once per non-null edge.
  void _layerSum(_LayerSum plan) {
    final root = _entry(1).single;
    final scan = _label(), step = _label(), done = _label();
    final node = _fresh(), sum = _fresh();
    _split(Jump(Edge(scan, [root, _number(plan.leaf)])), scan, [node, sum]);
    final child = _add(LoadReference(node, heapFormat.offsetOf(0)));
    _split(Branch(child, Edge(step), Edge(done)), step, const []);
    final all = _add(MulI64(sum, _number(plan.arity)));
    final value = plan.inner == 0 ? all : _offset(all, plan.inner);
    _split(Jump(Edge(scan, [child, value])), done, const []);
    _end(Return(sum));
  }
}

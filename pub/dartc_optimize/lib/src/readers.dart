part of '../dartc_optimize.dart';

/// Both alternatives read two scalar fields from the same object and
/// combine them identically. Only the second offset varies with the tag.
MirFunction? _projectRead(MirFunction body) {
  if (body.blocks
      case [
        BasicBlock(
          :final id,
          parameters: [final p],
          definitions: [
            (final tag, ClassTag(:final receiver, :final pair)),
            (final key, IntLiteral(value: final boundary)),
            (final test, IntLess(:final left, :final right)),
          ],
          end: Branch(:final condition, :final yes, :final no),
        ),
        final a,
        final b,
        BasicBlock(
          id: final join,
          parameters: [final param],
          definitions: [],
          end: Return(:final value),
        ),
      ]
      when p == receiver &&
          tag == left &&
          key == right &&
          condition == test &&
          param == value &&
          yes.block == a.id &&
          yes.arguments.isEmpty &&
          no.block == b.id &&
          no.arguments.isEmpty) {
    final l = _readArm(a, p, join), r = _readArm(b, p, join);
    if (l == null || r == null || l.first != r.first || l.last == r.last) {
      return null;
    }
    final combine = switch ((l.op, r.op)) {
      (IntAdd(), IntAdd()) => IntAdd.new,
      (IntSubtract(), IntSubtract()) => IntSubtract.new,
      (IntMultiply(), IntMultiply()) => IntMultiply.new,
      _ => null,
    };
    if (combine == null) return null;
    return body.withBlocks([
      BasicBlock(
        id,
        [p],
        [
          (tag, ReadField(p, l.first)),
          (key, ReadTaggedField(p, boundary, l.last, r.last, pair: pair)),
          (test, combine(tag, key)),
        ],
        Return(test),
      ),
    ]);
  }
  return null;
}

({int first, int last, MirOp op})? _readArm(
  BasicBlock<MirOp> block,
  ValueId p,
  BlockId join,
) {
  if (block
      case BasicBlock(
        parameters: [],
        definitions: [
          (
            final u,
            ReadField(receiver: final a, field: final first, reference: false),
          ),
          (
            final v,
            ReadField(receiver: final b, field: final last, reference: false),
          ),
          (final y, final op),
        ],
        end: Jump(edge: Edge(:final block, arguments: [final out])),
      )
      when a == p && b == p && block == join && out == y) {
    if (mirInputs(op).toList() case [final l, final r] when l == u && r == v) {
      return (first: first, last: last, op: op);
    }
  }
  return null;
}

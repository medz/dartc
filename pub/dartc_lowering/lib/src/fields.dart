part of '../dartc_lowering.dart';

/// Two arms that only read or only write one field each of the same object,
/// then go on alike. The first read gives the result of either.
typedef _FieldChoice = ({
  FieldAccess yes,
  FieldAccess no,
  ValueId result,
  Edge next,
});

extension on _Lowering {
  /// Selects when only the field depends on a condition, with no branch to
  /// predict. An object known to have both fields gives both words at once,
  /// so that neither waits for the condition. Otherwise one access to the
  /// selected address stays on the path that makes it.
  Transfer _chooseField(Transfer end) {
    if (end is! Branch) return end;
    final choice = _fieldChoice(end);
    if (choice == null) return end;
    _absorbed.addAll([end.yes.block, end.no.block]);
    final (:yes, :no, :result, :next) = choice;
    final at = heapFormat.offsetOf(yes.field);
    final other = heapFormat.offsetOf(no.field);
    if (yes is ReadField && _hasField(yes.receiver, max(yes.field, no.field))) {
      final ifTrue = _add(_load(yes.receiver, at, yes.reference));
      final ifFalse = _add(_load(yes.receiver, other, yes.reference));
      _definitions.add((result, SelectI64(end.condition, ifTrue, ifFalse)));
      _keepPayload(result);
      return Jump(next);
    }
    final first = min(at, other);
    ValueId base(int offset) =>
        offset == first ? yes.receiver : _offset(yes.receiver, offset - first);
    final ifTrue = base(at), ifFalse = base(other);
    final address = _add(SelectI64(end.condition, ifTrue, ifFalse));
    switch (yes) {
      case WriteField(:final receiver, :final value, :final reference):
        _add(StoreWord(address, value, .word, first));
        if (reference) _named(receiver, value);
      case ReadField(:final reference):
        _definitions.add((result, _load(address, first, reference)));
        _keepPayload(result);
    }
    return Jump(next);
  }

  WordOp _load(ValueId address, int offset, bool reference) => reference
      ? LoadReference(address, offset)
      : LoadWord(address, .word, offset);

  /// Whether every way here has found an object with [field] in [receiver].
  bool _hasField(ValueId receiver, int field) => function.blocks.any(
    (b) =>
        _dominators.dominates(b.id, _sourceBlock) &&
        b.definitions.any(
          (d) => switch (d.$2) {
            FieldAccess access =>
              access.receiver == receiver && access.size > field,
            _ => false,
          },
        ),
  );

  _FieldChoice? _fieldChoice(Branch end) {
    final a = _privateArm(end.yes), b = _privateArm(end.no);
    if (a == null || b == null) return null;
    final (yes, onYes) = a.definitions.single;
    final (no, onNo) = b.definitions.single;
    final next = (a.end as Jump).edge, other = (b.end as Jump).edge;
    if (onYes is! FieldAccess ||
        onNo is! FieldAccess ||
        onYes.receiver != onNo.receiver ||
        onYes.reference != onNo.reference ||
        next.block != other.block) {
      return null;
    }
    final alike = switch ((onYes, onNo)) {
      (ReadField(), ReadField()) => true,
      (WriteField(:final value), WriteField(value: final same)) =>
        value == same,
      _ => false,
    };
    if (!alike) return null;
    for (final (i, v) in next.arguments.indexed) {
      final w = other.arguments[i];
      if ((v == yes) != (w == no) || v != yes && v != w) return null;
    }
    return (yes: onYes, no: onNo, result: yes, next: next);
  }

  /// A block of one operation that only this edge enters.
  BasicBlock<MirOp>? _privateArm(Edge edge) {
    final block = _sourceBlocks[edge.block]!;
    return edge.arguments.isEmpty &&
            block.parameters.isEmpty &&
            block.definitions.length == 1 &&
            block.end is Jump &&
            _entries[edge.block] == 1 &&
            !_exits.containsKey(edge.block)
        ? block
        : null;
  }
}

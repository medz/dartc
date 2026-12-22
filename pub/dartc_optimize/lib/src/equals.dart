part of '../dartc_optimize.dart';

/// What some blocks do, whatever numbers their values and labels have. Blocks
/// with equal forms do the same. What the blocks do not define is itself.
final class _Form(
  Iterable<BasicBlock<MirOp>> blocks, {
  Object? signature,
  final Declaration? _self,
  BlockId Function(BlockId)? leading,
}) {
  final _parts = <Object?>[];
  late final int _hash = Object.hashAll(_parts);

  this {
    final values = <ValueId, int>{}, labels = <BlockId, int>{};
    for (final b in blocks) {
      labels[b.id] = labels.length;
      for (final p in b.parameters) {
        values[p] = values.length;
      }
      for (final (id, _) in b.definitions) {
        values[id] = values.length;
      }
    }
    Object value(ValueId v) => values[v] ?? (v,);
    _parts.add(signature);
    for (final b in blocks) {
      _parts
        ..add(b.parameters.length)
        ..add(b.definitions.length);
      for (final (_, op) in b.definitions) {
        _parts
          ..add(_formOf(op))
          ..add(op.inputs.length)
          ..addAll(op.inputs.map(value));
      }
      _parts
        ..add(b.end.runtimeType)
        ..add(b.end.inputs.length)
        ..addAll(b.end.inputs.map(value));
      for (final Edge(:block) in b.end.edges) {
        _parts.add(labels[block] ?? (leading?.call(block) ?? block,));
      }
    }
  }

  /// A call to the function itself names no other.
  Object _formOf(MirOp op) => switch (op) {
    StaticCall(:final target, :final signature) when target == _self => (
      StaticCall,
      signature.form,
    ),
    _ => op.form,
  };

  @override
  int get hashCode => _hash;

  @override
  bool operator ==(Object other) =>
      other is _Form &&
      other._hash == _hash &&
      other._parts.length == _parts.length &&
      _parts.indexed.every((part) => part.$2 == other._parts[part.$1]);
}

/// Gives equal blocks one place. A back edge keeps the block that it leaves,
/// and so does a value that another block reads.
MirFunction _shareEqual(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final homes = {
    for (final b in body.blocks) ...{
      for (final p in b.parameters) p: b.id,
      for (final (id, _) in b.definitions) id: b.id,
    },
  };
  final read = {
    for (final b in body.blocks)
      for (final v in [
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      ])
        if (homes[v] != b.id) homes[v],
  };
  final caught = _caughtTargets(body.blocks);
  final first = <_Form, BlockId>{}, shared = <BlockId, BlockId>{};
  final warm = <BlockId>{};
  BlockId place(BlockId id) => shared[id] ?? id;
  // What a block leads to has its place before the block itself.
  for (final b in body.blocks.skip(1).toList().reversed) {
    if (b.end is Catch ||
        read.contains(b.id) ||
        caught.contains(b.id) ||
        b.end.edges.any((e) => e.block.index <= b.id.index)) {
      continue;
    }
    final kept = first.putIfAbsent(_Form([b], leading: place), () => b.id);
    if (kept != b.id) shared[b.id] = kept;
    if (!b.cold) warm.add(kept);
  }
  if (shared.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      if (!shared.containsKey(b.id))
        BasicBlock(b.id, b.parameters, b.definitions, switch (mapTransfer(
          b.end,
          (v) => v,
          place,
        )) {
          Branch(:final yes, :final no) when _isSame(yes, no) => Jump(yes),
          final end => end,
        }, cold: b.cold && !warm.contains(b.id)),
  ]);
}

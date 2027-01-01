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
        // A trace shows the line, which one of the two would lose.
        if (op.sourceLine case final line? when !line.isNoted) {
          _parts.add(line);
        }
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

  /// A call to the function itself names no other. Code can do the same with
  /// objects of which it knows different sizes.
  Object _formOf(MirOp op) => switch (op) {
    FieldAccess() => op.sized(0).form,
    StaticCall(:final target, :final signature) when target == _self => (
      StaticCall,
      signature,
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

/// The same number for all blocks with equal forms, and found at less cost.
int _shapeOf(BasicBlock<MirOp> b) {
  var shape = Object.hash(
    b.parameters.length,
    b.definitions.length,
    b.end.runtimeType,
    b.end.inputs.length,
  );
  for (final (_, op) in b.definitions) {
    shape = shape * 31 + op.runtimeType.hashCode & 0xffffffff;
  }
  return shape;
}

/// The first function of each form. The form of one that is alone with its
/// shape is never made.
final class _FirstOfForm(
  final MirFunction? Function(Declaration) _bodyOf,
  final Object? Function(Declaration)? _home,
) {
  /// The function that is alone with its shape, or null once it is not.
  final _alone = <int, Declaration?>{};

  /// The functions of each form that has company, by its hash. The form itself
  /// takes more room than the function, so it is made again to compare it.
  final _forms = <int, List<Declaration>>{};

  /// The function that did what [body] does before, or [body] itself.
  Declaration of(MirFunction body) {
    final shape = Object.hashAll(body.blocks.map(_shapeOf));
    final id = body.declaration, first = _alone[shape];
    if (first == id || !_alone.containsKey(shape)) return _alone[shape] = id;
    if (first != null) {
      _alone[shape] = null;
      _note(_formOf(_bodyOf(first)!), first);
    }
    final form = _formOf(body);
    for (final other in _forms[form.hashCode] ?? const <Declaration>[]) {
      if (other == id || _formOf(_bodyOf(other)!) == form) return other;
    }
    _note(form, id);
    return id;
  }

  void _note(_Form form, Declaration id) =>
      (_forms[form.hashCode] ??= []).add(id);

  _Form _formOf(MirFunction body) => _Form(
    body.blocks,
    signature: (body.signature, _home?.call(body.declaration)),
    self: body.declaration,
  );
}

/// Joins paths and gives equal blocks one place. A choice between equal blocks
/// is none, which can make the block before them equal to another.
MirFunction _joinEqual(MirFunction body) {
  var joined = _joinPaths(body);
  while (true) {
    final shared = _shareEqual(_computeBehind(joined));
    if (identical(shared, joined)) return joined;
    joined = _joinPaths(shared);
  }
}

/// Gives equal blocks one place. A back edge keeps the block that it leaves,
/// and so does a value that another block reads.
MirFunction _shareEqual(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final shapes = [for (final b in body.blocks) _shapeOf(b)];
  final counts = <int, int>{};
  for (final shape in shapes) {
    counts[shape] = (counts[shape] ?? 0) + 1;
  }
  if (counts.length == shapes.length) return body;
  final homes = body.homes, read = <BlockId>{};
  for (final b in body.blocks) {
    void reads(ValueId v) {
      if (homes[v] case final home? when home != b.id) read.add(home);
    }

    for (final (_, op) in b.definitions) {
      for (final input in op.inputs) {
        reads(input);
      }
    }
    for (final input in b.end.inputs) {
      reads(input);
    }
  }
  final caught = _caughtTargets(body.blocks);
  final first = <_Form, BlockId>{}, shared = <BlockId, BlockId>{};
  final warm = <BlockId>{}, known = <BlockId, BasicBlock<MirOp>>{};
  BlockId place(BlockId id) => shared[id] ?? id;
  // What a block leads to has its place before the block itself.
  for (var i = body.blocks.length - 1; i > 0; i--) {
    final b = body.blocks[i];
    if (counts[shapes[i]] == 1 ||
        b.end is Catch ||
        read.contains(b.id) ||
        caught.contains(b.id) ||
        b.end.edges.any((e) => e.block.index <= b.id.index)) {
      continue;
    }
    final kept = first.putIfAbsent(_Form([b], leading: place), () => b.id);
    if (kept != b.id) shared[b.id] = kept;
    known[kept] = _knownToBoth(known[kept] ?? b, b);
    if (!b.cold) warm.add(kept);
  }
  if (shared.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      if (!shared.containsKey(b.id))
        (known[b.id] ?? b).changed(
          end: switch (mapTransfer(b.end, (v) => v, place)) {
            Branch(:final yes, :final no) when _isSame(yes, no) => Jump(yes),
            final end => end,
          },
          cold: b.cold && !warm.contains(b.id),
        ),
  ]);
}

/// [kept] with no more knowledge of its objects than [other] has, which does
/// the same, and with the lines of both.
BasicBlock<MirOp> _knownToBoth(
  BasicBlock<MirOp> kept,
  BasicBlock<MirOp> other,
) => kept.changed(
  definitions: [
    for (final (i, (id, op)) in kept.definitions.indexed)
      (
        id,
        switch ((op, other.definitions[i].$2)) {
          (FieldAccess a, FieldAccess b) when b.size < a.size => a.sized(
            b.size,
          ),
          (_, final same) => op.alsoAt(same.sourceLine),
        },
      ),
  ],
);

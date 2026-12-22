part of '../dartc_lowering.dart';

/// Keeps in its frame each new object that nothing reaches once the function
/// that makes it returns. What such an object holds is a root while the
/// function runs, so [layouts] tells which fields hold objects.
Map<Declaration, MirFunction> placeInstances(
  Map<Declaration, MirFunction> bodies,
  Map<int, InstanceEdges> layouts,
) {
  final candidates = {
    for (final f in bodies.values)
      if (_needsPlacement(f)) f.declaration,
  };
  if (candidates.isEmpty) return bodies;
  final escaping = _Escapes(bodies).outliving;
  return {
    ...bodies,
    for (final id in candidates) id: _placed(bodies[id]!, escaping, layouts),
  };
}

bool _needsPlacement(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any(
    (d) => switch (d.$2) {
      NewInstance(storage: .unlessEscaping) ||
      NewByteList(storage: .unlessEscaping) => true,
      _ => false,
    },
  ),
);

/// A longer list costs more to clear than to allocate, and frames stay small.
const _frameBytes = 256;

MirFunction _placed(
  MirFunction body,
  Set<_Input> escaping,
  Map<int, InstanceEdges> layouts,
) {
  // A frame ends at the first suspension.
  final suspends = body.blocks.any(
    (b) => b.definitions.any((d) => d.$2 is Suspend),
  );
  final bounds = _LoopBounds(body);
  bool leaves(ValueId id) =>
      suspends || escaping.contains((body.declaration, id));
  MirOp place(ValueId id, MirOp op) {
    if (op case NewByteList(
      :final classTag,
      :final length,
      :final cleared,
      storage: .unlessEscaping,
    )) {
      final bytes = bounds.literal(length);
      return NewByteList(
        classTag,
        length,
        storage: leaves(id) || bytes == null || bytes > _frameBytes
            ? .heap
            : .frame,
        cleared: cleared,
      );
    }
    if (op case NewInstance(
      :final classTag,
      :final fields,
      storage: .unlessEscaping,
    )) {
      return leaves(id)
          ? NewInstance(classTag, fields, storage: .heap)
          : NewInstance(
              classTag,
              fields,
              traced: layouts[classTag]?.strong ?? const [],
            );
    }
    return op;
  }

  return body.withBlocks([
    for (final block in body.blocks)
      BasicBlock(
        block.id,
        block.parameters,
        [for (final (id, op) in block.definitions) (id, place(id, op))],
        block.end,
        cold: block.cold,
      ),
  ]);
}

/// Which values can outlive the frame of the function that has them: those
/// that it returns, stores or passes on to code outside the program. A field
/// written right after its object was made lives as long as that object does,
/// or what reads the field. An address within an object is good only as long
/// as something keeps the object, so it does not count.
///
/// Each value enters each queue at most once, even when several functions call
/// one another.
final class _Escapes(final Map<Declaration, MirFunction> _bodies) {
  /// The objects that can outlive their frame.
  final outliving = <_Input>{};

  /// The objects with fields whose objects can.
  final _opened = <_Input>{};
  final _pending = <(_Input, bool)>[];

  /// The object that each field was read from, and what each new object got
  /// in the block that made it.
  final _readFrom = <_Input, _Input>{}, _holds = <_Input, List<_Input>>{};
  final _fresh = <ValueId>{};
  Object? _block;

  this {
    final incoming = _argumentSources(_bodies, _visit);
    for (final f in _bodies.values) {
      for (final block in f.blocks) {
        if (block.end case Return(:final value)) {
          _outlives((f.declaration, value));
        }
        // The next iteration can still name an object while the instruction
        // that made it makes another one. One place in the frame cannot hold
        // both.
        for (final edge in block.end.edges) {
          if (edge.block.index <= block.id.index) {
            for (final v in edge.arguments) {
              _outlives((f.declaration, v));
            }
          }
        }
      }
    }
    while (_pending.isNotEmpty) {
      final (value, whole) = _pending.removeLast();
      incoming[value]?.forEach(whole ? _outlives : _open);
      if (_readFrom[value] case final object?) _open(object);
      if (!whole) _holds[value]?.forEach(_outlives);
    }
  }

  void _outlives(_Input value) {
    if (outliving.add(value)) _pending.add((value, true));
    _open(value);
  }

  void _open(_Input value) {
    if (_opened.add(value)) _pending.add((value, false));
  }

  void _visit(Declaration from, BlockId block, ValueId id, MirOp op) {
    if (_block != (from, block)) {
      _block = (from, block);
      _fresh.clear();
    }
    switch (op) {
      case NewInstance():
        _fresh.add(id);
      case ReadField(:final receiver, reference: true):
        _readFrom[(from, id)] = (from, receiver);
      case WriteField(:final receiver, :final value, reference: true)
          when _fresh.contains(receiver):
        (_holds[(from, receiver)] ??= []).add((from, value));
      case WriteField(:final value) ||
          WriteElement(:final value) ||
          WriteCell(:final value) ||
          WriteBinding(:final value):
        _outlives((from, value));
      case ReadField() ||
          ClassTag() ||
          IdentityHash() ||
          KeepAlive() ||
          PayloadOf() ||
          ReadSpan() ||
          WriteSpan() ||
          CopySpan() ||
          FillSpan() ||
          ReadByte() ||
          WriteByte() ||
          ElementCount() ||
          FromGeneral() ||
          ValueTag() ||
          ScalarOp():
        break;
      default:
        for (final v in op.inputs) {
          _outlives((from, v));
        }
    }
  }
}

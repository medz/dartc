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
  final escapes = _Escapes(bodies);
  return {
    ...bodies,
    for (final id in candidates) id: _placed(bodies[id]!, escapes, layouts),
  };
}

bool _needsPlacement(MirFunction body) => body.blocks.any(
  (b) =>
      (b.has(.object) || b.has(.bytes)) &&
      b.definitions.any(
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
  _Escapes escapes,
  Map<int, InstanceEdges> layouts,
) {
  // A frame ends at the first suspension.
  final suspends = body.has(.suspension);
  final bounds = _LoopBounds(body);
  bool leaves(ValueId id) => suspends || escapes.outlives(body.declaration, id);
  MirOp place(ValueId id, MirOp op) {
    if (op case NewByteList(
      :final classTag,
      :final length,
      :final cleared,
      :final named,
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
        named: named,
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

  return body.withBlocks(body.blocks.map((b) => b.replacing(place)));
}

/// Which values can outlive the frame of the function that has them: those
/// that it returns, stores or passes on to code outside the program. A field
/// written right after its object was made lives as long as that object does,
/// or what reads the field. An address within an object is good only as long
/// as something keeps the object, so it does not count.
///
/// Each value enters each queue at most once, even when several functions call
/// one another.
final class _Escapes(Map<Declaration, MirFunction> bodies) {
  final _values = _Values(bodies);

  /// The objects that can outlive their frame, and those with fields whose
  /// objects can.
  late final _outliving = Uint8List(_values.count),
      _opened = Uint8List(_values.count);

  /// Values yet to follow, twice their number and one more for one that
  /// outlives its frame itself.
  final _pending = <int>[];

  /// The object that each field was read from, and what each new object got
  /// in the block that made it.
  final _readFrom = <int, int>{}, _holds = <int, List<int>>{};
  final _fresh = <int>{};
  BlockId? _block;

  this {
    final incoming = _values.sources(_visit);
    for (final f in bodies.values) {
      final own = _values[f.declaration];
      for (final block in f.blocks) {
        if (block.end case Return(:final value)) _outlives(own + value.index);
        // The next iteration can still name an object while the instruction
        // that made it makes another one. One place in the frame cannot hold
        // both.
        for (final edge in block.end.edges) {
          if (edge.block.index <= block.id.index) {
            for (final v in edge.arguments) {
              _outlives(own + v.index);
            }
          }
        }
      }
    }
    while (_pending.isNotEmpty) {
      final next = _pending.removeLast(), value = next >> 1, whole = next.isOdd;
      incoming[value]?.forEach(whole ? _outlives : _open);
      if (_readFrom[value] case final object?) _open(object);
      if (!whole) _holds[value]?.forEach(_outlives);
    }
  }

  bool outlives(Declaration owner, ValueId id) =>
      _outliving[_values.of(owner, id)] != 0;

  void _outlives(int value) {
    if (_outliving[value] == 0) {
      _outliving[value] = 1;
      _pending.add(value << 1 | 1);
    }
    _open(value);
  }

  void _open(int value) {
    if (_opened[value] != 0) return;
    _opened[value] = 1;
    _pending.add(value << 1);
  }

  void _visit(int own, BlockId block, ValueId id, MirOp op) {
    if (_block != block) {
      _block = block;
      _fresh.clear();
    }
    switch (op) {
      case NewInstance():
        _fresh.add(own + id.index);
      case ReadField(:final receiver, reference: true):
        _readFrom[own + id.index] = own + receiver.index;
      case WriteField(:final receiver, :final value, reference: true)
          when _fresh.contains(own + receiver.index):
        (_holds[own + receiver.index] ??= []).add(own + value.index);
      case WriteField(:final value) ||
          WriteElement(:final value) ||
          WriteCell(:final value) ||
          WriteBinding(:final value):
        _outlives(own + value.index);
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
          _outlives(own + v.index);
        }
    }
  }
}

/// [body] with each new object on the heap, whatever becomes of it.
MirFunction placeOnHeap(MirFunction body) => !_needsPlacement(body)
    ? body
    : body.withBlocks(
        body.blocks.map(
          (b) => b.replacing(
            (_, op) => switch (op) {
              NewInstance(
                :final classTag,
                :final fields,
                storage: .unlessEscaping,
              ) =>
                NewInstance(classTag, fields, storage: .heap),
              NewByteList(
                :final classTag,
                :final length,
                :final cleared,
                :final named,
                storage: .unlessEscaping,
              ) =>
                NewByteList(
                  classTag,
                  length,
                  storage: .heap,
                  cleared: cleared,
                  named: named,
                ),
              _ => op,
            },
          ),
        ),
      );

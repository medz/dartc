part of '../dartc_lowering.dart';

/// Gives each edge from one loop straight into another a block of its own,
/// where what only the second loop needs can go.
List<BasicBlock<WordOp>> _withWaysIn(
  List<BasicBlock<WordOp>> blocks,
  BlockId Function() label,
) {
  final numbered = NumberedBlocks(blocks);
  if (!numbered.leadBack) return blocks;
  final dominators = Dominators.of(numbered);
  if (dominators.loops.isEmpty) return blocks;
  bool crosses(BlockId from, BlockId to) =>
      dominators.loops[to]?.contains(from) == false &&
      dominators.around(from).any((loop) => !loop.contains(to));
  final out = <BasicBlock<WordOp>>[];
  for (final b in blocks) {
    final ways = <BasicBlock<WordOp>>[];
    Edge split(Edge edge) {
      if (b.end is! Branch || !crosses(b.id, edge.block)) return edge;
      final id = label();
      ways.add(BasicBlock(id, const [], const [], Jump(edge)));
      return Edge(id);
    }

    out
      ..add(b.changed(end: b.end.mapEdges(split)))
      ..addAll(ways);
  }
  return out;
}

/// Something that reads a value: the block it is in, and its place there. What
/// moves takes the place of what it stands before.
extension type const _Reader._(int _bits) implements Object {
  new(BlockId block, int place) : this._(block.index << 32 | place);

  BlockId get block => BlockId(_bits >> 32);
  int get place => _bits & 0xffffffff;
}

/// Computes each word where every path needs it, but in no loop that it was
/// not in before. Other paths then do without the work, and no register holds
/// the word on the way. What it is computed from may be needed for longer, so
/// at most one of its inputs is not needed there anyway.
final class _Sinking(final List<BasicBlock<WordOp>> _blocks, final int _limit) {
  late final _dominators = Dominators(_blocks);
  final _definitions = BlockTable<List<(ValueId, WordOp)>>();

  /// Behind all of a block but a call whose throw it catches and the lanes of
  /// its result, which stay last.
  final _ends = BlockTable<_Reader>();
  final _homes = ValueTable<BlockId>(_limit);
  final _constants = ValueSet(_limit);
  final _readers = ValueTable<List<_Reader>>(_limit);

  /// What has moved before each place of a block.
  final _moved = <_Reader, List<(ValueId, WordOp)>>{};

  List<BasicBlock<WordOp>> build() {
    for (final b in _blocks) {
      final definitions = _definitions[b.id] = b.definitions;
      for (final p in b.parameters) {
        _homes[p] = b.id;
      }
      for (final (i, (id, op)) in definitions.indexed) {
        _homes[id] = b.id;
        if (op is ConstI64) _constants.add(id);
        _read(op.inputs, _Reader(b.id, i));
      }
      final end = _ends[b.id] = _Reader(b.id, switch (b.end) {
        Catch(:final call) => definitions.lastIndexWhere((d) => d.$1 == call),
        _ => definitions.length,
      });
      _read(b.end.inputs, end);
      for (final edge in b.end.edges) {
        _read(edge.arguments, end);
      }
    }
    final gone = ValueSet(_limit);
    // What reads a value comes after it and moves first.
    for (final home in _dominators.order.reversed) {
      final definitions = _definitions[home]!;
      for (var i = definitions.length - 1; i >= 0; i--) {
        final d = definitions[i];
        if (_target(d, home) case final to?) {
          _move(d, _Reader(home, i), to);
          gone.add(d.$1);
        }
      }
    }
    if (_moved.isEmpty) return _blocks;
    return [
      for (final b in _blocks)
        b.changed(
          definitions: [
            for (final (i, d) in b.definitions.indexed) ...[
              ...?_moved[_Reader(b.id, i)],
              if (!gone.contains(d.$1)) d,
            ],
            ...?_moved[_Reader(b.id, b.definitions.length)],
          ],
        ),
    ];
  }

  void _read(Iterable<ValueId> values, _Reader reader) {
    for (final v in values) {
      (_readers[v] ??= []).add(reader);
    }
  }

  BlockId? _target((ValueId, WordOp) definition, BlockId home) {
    final (id, op) = definition;
    final readers = _readers[id];
    if (readers == null ||
        !_movable(op) ||
        readers.any((r) => r.block == home)) {
      return null;
    }
    var to = readers.first.block;
    for (final r in readers) {
      if (r.block != to) to = _dominators.common(to, r.block);
    }
    while (_dominators.around(to).any((loop) => !loop.contains(home))) {
      to = _dominators.parent(to);
    }
    if (to == home) return null;
    final passed = _dominators.around(to);
    bool needed(ValueId v) =>
        _constants.contains(v) ||
        _readers[v]!.any((r) => r.block == to) ||
        passed.any((loop) => !loop.contains(_homes[v]));
    return op.inputs.where((v) => !needed(v)).length > 1 ? null : to;
  }

  /// A lane has to be read right after its call. The collector finds an object
  /// in a grant only by its own address.
  static bool _movable(WordOp op) =>
      op is ComputeOp &&
      op is! ConstI64 &&
      op is! StackSpace &&
      op is! ResultLane &&
      op is! ObjectAddress;

  /// Puts [definition] before what reads it first, where a target can still
  /// make one instruction of both.
  void _move((ValueId, WordOp) definition, _Reader from, BlockId to) {
    final (id, op) = definition;
    var reader = _ends[to]!;
    for (final r in _readers[id]!) {
      if (r.block == to && r.place < reader.place) reader = r;
    }
    final others = _moved[reader] ??= [];
    final before = others.indexWhere((d) => d.$2.inputs.contains(id));
    others.insert(before < 0 ? others.length : before, definition);
    _homes[id] = to;
    for (final v in op.inputs) {
      final readers = _readers[v]!;
      readers[readers.indexOf(from)] = reader;
    }
  }
}

/// Lets what is computed from one word follow the last read of that in its
/// block unless it is read before. One register can then hold both, as for a
/// counter and its next value. If the last read is such a word too, it has the
/// register already.
List<BasicBlock<WordOp>> _lateSteps(
  List<BasicBlock<WordOp>> blocks,
  int limit,
) {
  final constants = ValueSet(limit), last = Int32List(limit);
  for (final b in blocks) {
    for (final (id, op) in b.definitions) {
      if (op is ConstI64) constants.add(id);
    }
  }
  ValueId? source(WordOp op) {
    if (!_Sinking._movable(op)) return null;
    ValueId? only;
    for (final v in op.inputs) {
      if (v == only || constants.contains(v)) continue;
      if (only != null) return null;
      only = v;
    }
    return only;
  }

  return [for (final b in blocks) _withLateSteps(b, source, last)];
}

/// [last] gets the last place in [block] that reads each value, which lies past
/// all operations for one that its end reads.
BasicBlock<WordOp> _withLateSteps(
  BasicBlock<WordOp> block,
  ValueId? Function(WordOp) source,
  Int32List last,
) {
  final definitions = block.definitions;
  for (final (i, (_, op)) in definitions.indexed) {
    for (final v in op.inputs) {
      last[v.index] = i;
    }
  }
  for (final v in block.end.inputs) {
    last[v.index] = definitions.length;
  }
  bool accesses(int i) => switch (definitions.elementAtOrNull(i)?.$2) {
    LoadWord() || LoadReference() || StoreWord() => true,
    _ => false,
  };
  final late = <int, List<(ValueId, WordOp)>>{}, moved = <ValueId>{};
  for (final (i, (id, op)) in definitions.indexed) {
    final from = source(op);
    if (from == null) continue;
    var to = last[from.index];
    if (to == definitions.length) continue;
    final reader = definitions[to].$2;
    if (reader is CallOp || source(reader) == from) continue;
    // Two accesses that a target can join stay together.
    while (accesses(to) && accesses(to + 1)) {
      to++;
    }
    if (definitions
        .getRange(i + 1, to + 1)
        .any((d) => d.$2.inputs.contains(id))) {
      continue;
    }
    (late[to] ??= []).add((id, op));
    moved.add(id);
  }
  if (moved.isEmpty) return block;
  return block.changed(
    definitions: [
      for (final (i, d) in definitions.indexed) ...[
        if (!moved.contains(d.$1)) d,
        ...?late[i],
      ],
    ],
  );
}

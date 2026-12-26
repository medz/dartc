part of '../dartc_optimize.dart';

/// Gives a loop that carries a number from trip to trip only to ask for it a
/// part of its own for each number, where the way through it is decided. A
/// part also knows what the loop was told of values that no trip changes. The
/// parts together are less than the loop with its questions, so the program
/// shrinks and this ends.
MirFunction _separate(MirFunction body) {
  for (var f = body; ;) {
    if (f.blocks.length < 4) return f;
    final loops = _Entered(f);
    final next = loops.headers
        .map((header) => _Parts(loops, header).separated())
        .nonNulls
        .firstOrNull;
    if (next == null) return f;
    f = next;
  }
}

/// The numbers and answers that hold where a copy of [block] starts, by their
/// place in what the loop asks.
final class _Part(
  final BasicBlock<MirOp> block,
  final BlockId id,
  final List<int?> known,
) {
  /// The edge that the end of the block takes, or null if either may be.
  Edge? decided;

  /// Where each edge leads that does not leave the parts.
  final next = Map<Edge, BlockId>.identity();
}

final class _Parts(final _Entered _loops, final BlockId _header) {
  late final _body = _loops.body;
  late final _graph = _loops.graph;
  late final _loop = _loops.loop(_header);
  late final _uses = _useCounts(_body);

  /// The loop, and the tests that only its exits lead to.
  late final _region = {
    ..._loop,
    for (final id in _loop)
      for (final Edge(:block) in _graph.blocks[id]!.end.edges)
        if (_graph.incoming[block]!.every((b) => _loop.contains(b.id)) &&
            _graph.blocks[block]!.end is Branch)
          block,
  };

  /// The parameters with only numbers from inside the loop, and the
  /// comparisons of what no trip changes.
  late final List<Object> _asked = [..._findTags(), ..._findQuestions()];

  /// The places in [_asked] that a block or one behind it asks for.
  late final _live = _findLive();

  final _parts = <(BlockId, String), _Part>{};
  final _copies = <BlockId, int>{};
  final _pending = <_Part>[];
  late var _next = _body.blockLimit;
  var _size = 0;

  MirFunction? separated() {
    if (!_asked.any((a) => a is ValueId && _isOwn(a))) return null;
    final limit = _region.fold(
      0,
      (sum, id) => sum + _sizeOf(_graph.blocks[id]!, decided: false),
    );
    final way = _loops.entering(_header)!;
    final enter = way.end.edges.firstWhere((e) => e.block == _header);
    final entry = _lead(enter, List.filled(_asked.length, null), const {});
    while (_pending.isNotEmpty) {
      final part = _pending.removeLast();
      if (!_follow(part) || _size >= limit) return null;
    }
    return _size < limit ? _rewritten(enter, entry) : null;
  }

  bool _isOwn(ValueId v) =>
      _loop.contains(_loops.homes[v]) && _graph.ops[v] == null;

  Iterable<BasicBlock<MirOp>> get _blocks =>
      _region.map((id) => _graph.blocks[id]!);

  /// What the end of [block] compares with a number, or takes as an answer.
  Object? _question(BasicBlock<MirOp> block) => switch (block.end) {
    Branch(:final condition) => _comparisonOf(_graph, condition),
    _ => null,
  };

  Iterable<ValueId> _findTags() {
    final tags = <ValueId>{};
    final pending = [
      for (final b in _blocks)
        ?switch (_question(b)) {
          (_, final ValueId v, int _) || (_, final ValueId v) => v,
          final ValueId v => v,
          _ => null,
        },
    ];
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      if (_isOwn(v) && tags.add(v)) pending.addAll(_graph.arguments[v] ?? []);
    }
    bool isNumber(ValueId v) =>
        tags.contains(v) ||
        _literalOf(_graph, v) != null ||
        !_loop.contains(_loops.homes[v]);
    for (var count = -1; count != tags.length;) {
      count = tags.length;
      tags.removeWhere((v) => !(_graph.arguments[v]?.every(isNumber) ?? false));
    }
    return tags;
  }

  Set<Object> _findQuestions() {
    bool isFixed(ValueId v) =>
        !_loop.contains(_loops.homes[v]) || _literalOf(_graph, v) != null;
    return {
      for (final b in _blocks)
        if (b.end case Branch(:final condition))
          if (_graph.ops[condition] case final BinaryWord op
              when op.inputs.every(isFixed))
            _question(b)!,
    };
  }

  /// Follows each number back from where it matters to where it is given.
  Map<BlockId, Set<int>> _findLive() {
    final live = <BlockId, Set<int>>{};
    for (final (i, asked) in _asked.indexed) {
      final home = asked is ValueId ? _loops.homes[asked] : null;
      final pending = [
        for (final b in _blocks)
          if (_reads(b, asked)) b.id,
      ];
      while (pending.isNotEmpty) {
        final id = pending.removeLast();
        if (!(live[id] ??= {}).add(i) || home == id) continue;
        pending.addAll([
          for (final b in _graph.incoming[id]!)
            if (_region.contains(b.id)) b.id,
        ]);
      }
    }
    return live;
  }

  bool _reads(BasicBlock<MirOp> b, Object asked) =>
      switch (_question(b)) {
        (_, final ValueId v, int _) ||
        (_, final ValueId v) when v == asked => true,
        final question => question == asked,
      } ||
      b.end.edges.any(
        (e) => e.arguments.indexed.any(
          (a) =>
              a.$2 == asked &&
              _asked.contains(_graph.blocks[e.block]!.parameters[a.$1]),
        ),
      );

  /// The part that [edge] leads to from where [known] holds, and also
  /// [learnt], what the edge itself tells.
  BlockId _lead(Edge edge, List<int?> known, Map<Object, int> learnt) {
    final block = _graph.blocks[edge.block]!, live = _live[block.id];
    int? given(int i) {
      if (!(live?.contains(i) ?? false)) return null;
      final asked = _asked[i];
      final at = asked is ValueId ? block.parameters.indexOf(asked) : -1;
      if (at < 0) return learnt[asked] ?? known[i];
      final v = edge.arguments[at], from = _asked.indexOf(v);
      return _literalOf(_graph, v) ?? (from < 0 ? null : known[from]);
    }

    final holds = List.generate(_asked.length, given);
    return (_parts[(block.id, holds.join(' '))] ??= _part(block, holds)).id;
  }

  _Part _part(BasicBlock<MirOp> block, List<int?> known) {
    final count = _copies[block.id] = (_copies[block.id] ?? 0) + 1;
    final part = _Part(block, count == 1 ? block.id : BlockId(_next++), known);
    _pending.add(part);
    return part;
  }

  /// Whether what [part] leads to can have a part for what is known.
  bool _follow(_Part part) {
    final _Part(:block, :known) = part;
    if (_copies[block.id]! > 1 && !_canRepeat(block)) return false;
    final question = _question(block), at = _asked.indexOf(question ?? block);
    if (block.end case Branch(:final condition, :final yes, :final no)) {
      final word = at >= 0 && known[at] != null
          ? known[at]
          : _known(_graph, block, condition, {
              for (final (i, asked) in _asked.indexed)
                if (asked is ValueId) asked: known[i],
            });
      if (word != null) part.decided = word != 0 ? yes : no;
    }
    _size += _sizeOf(block, decided: part.decided != null);
    final taken = part.decided;
    for (final edge in taken == null ? block.end.edges : [taken]) {
      if (!_region.contains(edge.block)) continue;
      final learnt = {
        if (block.end case Branch(:final yes, :final no)
            when at >= 0 && _asked[at] is! ValueId && yes.block != no.block)
          _asked[at]: identical(edge, yes) ? 1 : 0,
      };
      part.next[edge] = _lead(edge, known, learnt);
    }
    return true;
  }

  static bool _canRepeat(BasicBlock<MirOp> block) =>
      block.end is! Catch &&
      block.definitions.every(
        (d) =>
            !d.$2.effects.calls &&
            !d.$2.effects.collects &&
            d.$2.effects.allocates.isEmpty,
      );

  /// The operations of [block], without those that only a [decided] end needs.
  int _sizeOf(BasicBlock<MirOp> block, {required bool decided}) {
    final unread = <ValueId>{
      if (decided)
        for (final v in block.end.inputs)
          if (_uses[v] == 1) v,
    };
    return (block.end is Branch && !decided ? 1 : 0) +
        block.definitions
            .where(
              (d) =>
                  d.$2 is! IntLiteral &&
                  d.$2 is! NullLiteral &&
                  !unread.contains(d.$1),
            )
            .length;
  }

  MirFunction? _rewritten(Edge enter, BlockId entry) {
    final values = _Slots(_body);
    for (final MapEntry(key: id, value: count) in _copies.entries) {
      if (count > 1) _Slots.definedBy(_graph.blocks[id]!).forEach(values.add);
    }
    BasicBlock<MirOp> named(BasicBlock<MirOp> b, BlockId id, Transfer end) {
      final own = _Slots.definedBy(b), names = _Names(values);
      id == b.id ? names.keep(own) : names.rename(own);
      return names.block(
        id,
        b.parameters.map(names.use),
        [b],
        (use) => mapTransfer(end, use),
        cold: b.cold,
      );
    }

    final settled = values.settle([
      for (final b in _body.blocks)
        if (!_region.contains(b.id))
          named(
            b,
            b.id,
            b.end.mapEdges(
              (e) => identical(e, enter) ? Edge(entry, e.arguments) : e,
            ),
          ),
      for (final part in _parts.values)
        named(
          part.block,
          part.id,
          switch (part.decided) {
            final edge? => Jump(edge),
            null => part.block.end,
          }.mapEdges((e) => Edge(part.next[e] ?? e.block, e.arguments)),
        ),
    ]);
    return settled.dominators.isReducible
        ? _joinPaths(_inOrder(settled))
        : null;
  }
}

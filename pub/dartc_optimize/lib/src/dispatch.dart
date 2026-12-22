part of '../dartc_optimize.dart';

/// Dissolves a loop that starts each trip by asking which of several numbers
/// the last one left: every way back then leads straight to the answer. What
/// ways with different numbers share is made for each of them, if that is less
/// than the questions, so the program shrinks and this ends.
MirFunction _dispatch(MirFunction body) {
  for (var f = body; ;) {
    final next = [
      for (final header in f.dominators.loops.keys)
        if (header != f.blocks.first.id)
          for (final (i, _) in f.blockTable[header]!.parameters.indexed)
            (header, i),
    ].map((p) => _Dispatch(f, p.$1, p.$2).led()).nonNulls.firstOrNull;
    if (next == null) return f;
    f = next;
  }
}

/// The blocks that ask, in turn, and the edge that each answer takes.
typedef _Answer = ({List<BasicBlock<MirOp>> tests, List<Edge> edges});

/// What some ways into the shared blocks have in common: the blocks that they
/// lead through, and the answer for each edge from there to the header.
typedef _Fate = ({
  List<Edge> ways,
  Set<BlockId> through,
  Map<Edge, _Answer> answers,
});

/// The loop at [_header], if its parameter at [_place] tells what to do.
final class _Dispatch(
  final MirFunction _body,
  final BlockId _header,
  final int _place,
) {
  late final _graph = _LoopGraph(_body);
  late final _trips = _waysTo(_header);

  /// The edges to the header that have a number, and the blocks behind which
  /// it is still known by which edge they were entered.
  final _direct = <Edge, _Answer>{};
  final _shared = <BlockId>{};
  final _fates = <String, _Fate>{};

  late var _nextBlock = _body.blockLimit;
  late var _next = _body.valueLimit;

  /// The values whose blocks get copies, by their fields in [_object]. They
  /// are fields until it is clear which copy is behind each reader.
  final _slots = <ValueId, int>{};
  late final _object = ValueId(_next++);

  MirFunction? led() {
    final entries = _entries();
    return entries != null && _findAnswers(entries) && _isShorter()
        ? _rewritten()
        : null;
  }

  int? _literal(ValueId v) => _literalOf(_graph, v);

  /// The edges to [block] with the blocks that they leave. None may leave a
  /// caught call for another block than its handler.
  Map<Edge, BasicBlock<MirOp>> _waysTo(BlockId block) => {
    for (final b in _graph.incoming[block]!)
      for (final edge in b.end.edges)
        if (edge.block == block) edge: b,
  };

  /// The answer for a trip that is [given] these words, where they are known.
  _Answer? _answer(List<int?> given) {
    final known = <ValueId, int?>{};
    final tests = <BasicBlock<MirOp>>[], edges = <Edge>[];
    var block = _graph.blocks[_header]!;
    for (;;) {
      for (final (i, p) in block.parameters.indexed) {
        known[p] = given[i];
      }
      if (tests.contains(block)) return null;
      final next = switch (block.end) {
        Branch(:final condition, :final yes, :final no)
            when yes.block != no.block &&
                block.definitions.every((d) => d.$2 is ScalarOp) =>
          switch (_known(_graph, block, condition, known)) {
            final n? => n != 0 ? yes : no,
            null => null,
          },
        _ => null,
      };
      if (next == null) {
        return tests.isEmpty ? null : (tests: tests, edges: edges);
      }
      tests.add(block);
      edges.add(next);
      given = [for (final v in next.arguments) known[v] ?? _literal(v)];
      block = _graph.blocks[next.block]!;
    }
  }

  /// The edges into the shared blocks with the number that each gives, or null
  /// if one gives another value. What comes through a parameter of a block has
  /// its number from the edges to that block.
  Map<Edge, int>? _entries() {
    final entries = <Edge, int>{}, joins = <ValueId>{};
    final depth = _body.dominators.around(_header).length;
    final pending = <BasicBlock<MirOp>>[];
    final values = [
      for (final way in _trips.keys)
        if (_literal(way.arguments[_place]) == null) way.arguments[_place],
    ];
    if (values.length == _trips.length) return null;
    while (values.isNotEmpty) {
      final v = values.removeLast();
      if (!joins.add(v)) continue;
      final edges = _graph.arguments[v];
      if (edges == null) return null;
      values.addAll(edges.where((given) => _literal(given) == null));
    }
    for (final MapEntry(key: way, value: from) in _trips.entries) {
      if (from.end is Catch) return null;
      if (_literal(way.arguments[_place]) == null) pending.add(from);
    }
    while (pending.isNotEmpty) {
      final block = pending.removeLast();
      if (block.id == _header ||
          block.end is Catch ||
          _body.dominators.around(block.id).length != depth ||
          block.definitions.any((d) => d.$2.effects.calls)) {
        return null;
      }
      if (!_shared.add(block.id)) continue;
      final places = [
        for (final (i, p) in block.parameters.indexed)
          if (joins.contains(p)) i,
      ];
      if (places.length > 1) return null;
      for (final MapEntry(key: way, value: from) in _waysTo(block.id).entries) {
        final number = switch (places) {
          [final at] => _literal(way.arguments[at]),
          _ => null,
        };
        if (number == null) {
          pending.add(from);
        } else if (from.end is Catch) {
          return null;
        } else {
          entries[way] = number;
        }
      }
    }
    return entries;
  }

  bool _findAnswers(Map<Edge, int> entries) {
    for (final way in _trips.keys) {
      if (_shared.contains(_trips[way]!.id)) continue;
      final answer = _answer(way.arguments.map(_literal).toList());
      if (answer == null) return false;
      _direct[way] = answer;
    }
    for (final MapEntry(key: way, value: number) in entries.entries) {
      final through = _through(way.block), answers = <Edge, _Answer>{};
      for (final MapEntry(key: back, value: from) in _trips.entries) {
        if (!through.contains(from.id)) continue;
        final v = back.arguments[_place];
        final given = back.arguments.map(_literal).toList();
        given[_place] ??= _isFrom(v, way, through) ? number : null;
        final answer = _answer(given);
        if (answer == null) return false;
        answers[back] = answer;
      }
      final key = [
        for (final MapEntry(key: back, value: a) in answers.entries)
          '${_trips[back]!.id.index} ${a.tests.last.id.index} '
              '${a.edges.last.block.index}',
      ].join(' ');
      final fate = _fates[key] ??= (ways: [], through: {}, answers: {});
      fate.ways.add(way);
      fate.through.addAll(through);
      fate.answers.addAll(answers);
    }
    return true;
  }

  /// The shared blocks behind [entry], itself first. They have no cycle.
  Set<BlockId> _through(BlockId entry) {
    final through = {entry}, pending = [entry];
    while (pending.isNotEmpty) {
      for (final edge in _graph.blocks[pending.removeLast()]!.end.edges) {
        if (_shared.contains(edge.block) && through.add(edge.block)) {
          pending.add(edge.block);
        }
      }
    }
    return through;
  }

  /// Whether [v] is what [way] gives to one of the blocks [through] which it
  /// leads, however it gets there.
  bool _isFrom(ValueId v, Edge way, Set<BlockId> through) {
    for (final id in through) {
      final at = _graph.blocks[id]!.parameters.indexOf(v);
      if (at < 0) continue;
      if (id == way.block) return _literal(way.arguments[at]) != null;
      final inner = _waysTo(id).entries
          .where((e) => through.contains(e.value.id))
          .map((e) => e.key.arguments[at]);
      return inner.isNotEmpty && inner.every((v) => _isFrom(v, way, through));
    }
    return false;
  }

  static int _size(BasicBlock<MirOp> block) =>
      block.definitions
          .where((d) => d.$2 is! IntLiteral && d.$2 is! NullLiteral)
          .length +
      (block.end is Branch ? 1 : 0);

  bool _isShorter() {
    final answers = [
      ..._direct.values,
      for (final fate in _fates.values) ...fate.answers.values,
    ];
    final tests = {for (final a in answers) ...a.tests};
    final outside = {
      for (final b in _body.blocks)
        if (!tests.contains(b)) ...[
          for (final (_, op) in b.definitions) ...op.inputs,
          ...b.end.inputs,
          for (final e in b.end.edges) ...e.arguments,
        ],
    };
    final gone = tests.where(
      (b) => b.id == _header || _graph.incoming[b.id]!.every(tests.contains),
    );
    var saved = gone.fold(0, (sum, b) => sum + _size(b));
    for (final test in tests) {
      saved -=
          answers.length *
          test.definitions
              .where((d) => d.$2 is! IntLiteral && outside.contains(d.$1))
              .length;
    }
    for (final id in _shared) {
      final copies = _fates.values.where((f) => f.through.contains(id)).length;
      saved -= (copies - 1) * _size(_graph.blocks[id]!);
    }
    for (final block in tests.followedBy(
      _shared.map((id) => _graph.blocks[id]!),
    )) {
      for (final v in _defined(block)) {
        _slots[v] = _slots.length;
      }
    }
    return saved > 0;
  }

  static Iterable<ValueId> _defined(BasicBlock<MirOp> block) =>
      block.parameters.followedBy(block.definitions.map((d) => d.$1));

  MirFunction? _rewritten() {
    final made = <BasicBlock<MirOp>>[];
    Edge answered(Edge way, _Answer answer) {
      final id = BlockId(_nextBlock++);
      made.add(_answerBlock(id, way, answer));
      return Edge(id);
    }

    final ends = <Edge, Edge>{};
    _direct.forEach((way, answer) => ends[way] = answered(way, answer));
    for (final (i, fate) in _fates.values.indexed) {
      final copies = {
        for (final id in fate.through) id: i == 0 ? id : BlockId(_nextBlock++),
      };
      for (final way in fate.ways) {
        ends[way] = Edge(copies[way.block]!, way.arguments);
      }
      final backs = fate.answers.map(
        (way, answer) => MapEntry(way, answered(way, answer)),
      );
      if (i == 0) {
        ends.addAll(backs);
        continue;
      }
      for (final id in fate.through) {
        made.add(
          _copy(
            _graph.blocks[id]!,
            copies[id]!,
            (edge) =>
                backs[edge] ??
                Edge(copies[edge.block] ?? edge.block, edge.arguments),
          ),
        );
      }
    }
    final blocks = [
      for (final b in _body.blocks) _reading(b, (edge) => ends[edge] ?? edge),
      ...made,
    ];
    blocks.first = blocks.first.changed(
      definitions: [
        (_object, NewInstance(null, _slots.length)),
        ...blocks.first.definitions,
      ],
    );
    final settled = _CaptureFlow(_body.withBlocks(_reachable(blocks)), {
      _object,
    }).promote();
    return settled.dominators.isReducible ? _inOrder(settled) : null;
  }

  /// [block] with reads of the values that now have several definitions.
  BasicBlock<MirOp> _reading(BasicBlock<MirOp> block, Edge Function(Edge) to) {
    final names = _Names(this)..keep(_defined(block));
    return names.block(
      block.id,
      block.parameters,
      [block],
      (use) => mapTransfer(block.end.mapEdges(to), use),
      cold: block.cold,
    );
  }

  BasicBlock<MirOp> _copy(
    BasicBlock<MirOp> block,
    BlockId id,
    Edge Function(Edge) to,
  ) {
    final names = _Names(this)..rename(_defined(block));
    return names.block(
      id,
      block.parameters.map(names.use),
      [block],
      (use) => mapTransfer(block.end.mapEdges(to), use),
      cold: block.cold,
    );
  }

  /// The block that [way] leads to instead, behind the tests of [answer].
  BasicBlock<MirOp> _answerBlock(BlockId id, Edge way, _Answer answer) {
    final names = _Names(this);
    var edge = way;
    for (final (i, test) in answer.tests.indexed) {
      names.bind(test.parameters, edge.arguments.map(names.use).toList());
      names.rename(test.definitions.map((d) => d.$1));
      edge = answer.edges[i];
    }
    return names.block(
      id,
      const [],
      answer.tests,
      (use) => Jump(Edge(edge.block, edge.arguments.map(use))),
      cold: _trips[way]!.cold || _graph.blocks[edge.block]!.cold,
    );
  }

  /// Numbers the blocks so that only the ways back to a loop go down.
  static MirFunction _inOrder(MirFunction body) {
    final order = body.dominators.order;
    final numbers = {for (final (i, id) in order.indexed) id: BlockId(i)};
    final blocks = body.blockTable;
    return body.withBlocks([
      for (final id in order)
        BasicBlock(
          numbers[id]!,
          blocks[id]!.parameters,
          blocks[id]!.definitions,
          blocks[id]!.end.mapEdges((e) => Edge(numbers[e.block]!, e.arguments)),
          cold: blocks[id]!.cold,
        ),
    ]);
  }
}

/// What the values of the function are called in one block.
final class _Names(final _Dispatch _plan) {
  final _names = <ValueId, ValueId>{};
  final _read = <(ValueId, MirOp)>[];

  void keep(Iterable<ValueId> values) => bind(values, values.toList());

  void rename(Iterable<ValueId> values) =>
      bind(values, [for (final _ in values) ValueId(_plan._next++)]);

  void bind(Iterable<ValueId> values, List<ValueId> names) {
    for (final (i, v) in values.indexed) {
      _names[v] = names[i];
    }
  }

  ValueId use(ValueId v) => _names[v] ??= switch (_plan._slots[v]) {
    final slot? => () {
      final read = ValueId(_plan._next++);
      _read.add((read, ReadField(_plan._object, slot)));
      return read;
    }(),
    null => v,
  };

  /// A block of the definitions of [parts] that tells what it defines.
  BasicBlock<MirOp> block(
    BlockId id,
    Iterable<ValueId> parameters,
    List<BasicBlock<MirOp>> parts,
    Transfer Function(ValueId Function(ValueId)) end, {
    required bool cold,
  }) {
    final definitions = [
      for (final part in parts)
        for (final (v, op) in part.definitions) (use(v), op.withInputs(use)),
    ];
    final transfer = end(use);
    return BasicBlock(
      id,
      parameters,
      [
        ..._read,
        ...definitions,
        for (final part in parts)
          for (final v in _Dispatch._defined(part))
            if (_plan._slots[v] case final slot?)
              (ValueId(_plan._next++), WriteField(_plan._object, slot, use(v))),
      ],
      transfer,
      cold: cold,
    );
  }
}

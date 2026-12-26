part of '../dartc_optimize.dart';

/// A field, an array element, or with neither the class of the owner. A guard
/// can leave a read of one class in a path of another, whose field in the same
/// slot is not a reference. Only a reference read is a root. In a span the
/// owner is the address and an element has a width.
final class const _Place(
  final ValueId owner, {
  final int? field,
  final ValueId? index,
  final bool reference = false,
  final ({int bytes, int scale, bool signed})? span,
}) {
  @override
  bool operator ==(Object other) =>
      other is _Place &&
      owner == other.owner &&
      field == other.field &&
      index == other.index &&
      reference == other.reference &&
      span == other.span;

  @override
  int get hashCode => Object.hash(owner, field, index);
}

_Place? _readPlace(MirOp op) => switch (op) {
  ReadField(weak: true) => null,
  ReadField(:final receiver, :final field, :final reference) => _Place(
    receiver,
    field: field,
    reference: reference,
  ),
  ReadElement(:final array, :final index, :final reference) => _Place(
    array,
    index: index,
    reference: reference,
  ),
  ClassTag(:final receiver) => _Place(receiver),
  ReadSpan(
    :final address,
    :final index,
    :final bytes,
    :final scale,
    :final signed,
  ) =>
    _Place(
      address,
      index: index,
      span: (bytes: bytes, scale: scale, signed: signed),
    ),
  _ => null,
};

/// The kinds of places that [body] can find from an earlier read or store: what
/// it reads if it has a loop, or else what it also reads or stores elsewhere.
Set<_PlaceKind> _readAgain(MirFunction body) {
  final found = <_PlaceKind>{}, read = <_PlaceKind>{}, again = <_PlaceKind>{};
  var loops = false;
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      final kind = _PlaceKind.used(op);
      if (kind == null) continue;
      if (op is! WriteField && op is! WriteElement) read.add(kind);
      if (!found.add(kind) && read.contains(kind)) again.add(kind);
    }
    loops |= b.end.edges.any((e) => e.block.index <= b.id.index);
  }
  return loops ? read : again;
}

/// What some operations can change. Different values can name one object,
/// so a store changes the same field of every owner that is not known to be
/// another one. An element of an array is never a field of an instance,
/// but for the types that `_typeWithin` reads, which nothing writes after the
/// object is made.
final class _Changes(final _Loops _loops) {
  final _written = <int, Set<ValueId>>{};

  /// Fields that change in objects that no value here names.
  final _elsewhere = <int>{};
  bool _elements = false, _fields = false, _spans = false;

  void add(MirOp op) {
    switch (op) {
      case WriteField(:final field, :final receiver):
        (_written[field] ??= {}).add(receiver);
      case StaticCall(:final arguments, :final writes?):
        for (final (argument, field) in writes.fields) {
          if (argument < 0) {
            _elsewhere.add(field);
          } else {
            (_written[field] ??= {}).add(arguments[argument]);
          }
        }
        _elements |= writes.elements;
        _spans = true;
      default:
        final Effects(:calls, :writes) = op.effects;
        _fields |= calls;
        _elements |= calls || writes.contains(MemoryKind.elements);
        _spans |=
            calls || writes.any((kind) => kind == .bytes || kind == .native);
    }
  }

  /// The kinds of places to look at, unless every field can change.
  Iterable<_PlaceKind> get kinds => [
    ..._written.keys.followedBy(_elsewhere).map(_PlaceKind.new),
    if (_elements) .elements,
    if (_spans) .spans,
  ];

  bool reaches(_PlaceKind kind) => kind == .elements
      ? _elements
      : kind == .spans
      ? _spans
      : _fields ||
            _written.containsKey(kind.number) ||
            _elsewhere.contains(kind.number);

  bool keeps(_Place place) {
    if (place.span != null) return !_spans;
    if (place.index != null) return !_elements;
    final owners = _written[place.field];
    return !_fields &&
        !_elsewhere.contains(place.field) &&
        (owners == null ||
            owners.every((other) => _loops.differ(other, place.owner)));
  }
}

/// Where each value is defined, by its number: a block and the place there, or
/// -1 for a parameter.
final class _Homes(int limit) {
  final _blocks = List.filled(limit, 0, growable: true);
  final _indices = List.filled(limit, 0, growable: true);

  BlockId block(ValueId v) => BlockId(_blocks[v.index]);
  int index(ValueId v) => _indices[v.index];

  void put(ValueId v, BlockId block, int index) {
    while (_blocks.length <= v.index) {
      _blocks.add(0);
      _indices.add(0);
    }
    _blocks[v.index] = block.index;
    _indices[v.index] = index;
  }
}

/// The loops of a function by header. Every path into a loop enters its
/// header, so what the loop keeps has the same value on each iteration.
final class _Loops(final _LoopGraph graph, final Dominators<MirOp> dominators) {
  final _changes = <BlockId, _Changes>{};
  final _reads = <Set<BlockId>, Map<_Place, MirOp>>{};

  late final homes = _homesIn(graph.body);

  static _Homes _homesIn(MirFunction body) {
    final homes = _Homes(body.valueLimit);
    for (final b in body.blocks) {
      for (final p in b.parameters) {
        homes.put(p, b.id, -1);
      }
      for (var i = 0; i < b.definitions.length; i++) {
        homes.put(b.definitions[i].$1, b.id, i);
      }
    }
    return homes;
  }

  /// The fields that the function reads.
  late final _read = {
    for (final b in graph.body.blocks)
      for (final (_, op) in b.definitions)
        if (op case ReadField(:final field)) field,
  };

  /// The places outside of spans that the blocks of [loop] read, each with
  /// the last read of it.
  Map<_Place, MirOp> reads(Set<BlockId> loop) => _reads[loop] ??= {
    for (final block in loop)
      for (final (_, op) in graph.blocks[block]!.definitions)
        if (_readPlace(op) case final place? when place.span == null) place: op,
  };

  /// Whether two values name different objects because one was there before
  /// the other was made.
  bool differ(ValueId a, ValueId b) => _made(a, after: b) || _made(b, after: a);

  bool _made(ValueId v, {required ValueId after}) {
    if (graph.ops[v] is! NewInstance) return false;
    final block = homes.block(v), before = homes.block(after);
    return block == before
        ? homes.index(after) < homes.index(v)
        : dominators.dominates(before, block);
  }

  Iterable<BasicBlock<MirOp>> entering(BlockId block) =>
      (graph.incoming[block] ?? const []).where(
        (b) => !blocks(block).contains(b.id),
      );

  /// The blocks of the loop at [header], or none if it heads no loop.
  Set<BlockId> blocks(BlockId header) => dominators.loops[header] ?? const {};

  _Changes changes(BlockId header) => _changes.putIfAbsent(header, () {
    final result = _Changes(this);
    for (final id in blocks(header)) {
      for (final (_, op) in graph.blocks[id]!.definitions) {
        result.add(op);
      }
    }
    return result;
  });
}

/// Reads that find what an earlier read or store of the same place left.
/// At a join only what every path agrees on is known. A loop first drops
/// what any of its blocks can change. If every way to its header still knows
/// such a field, a parameter carries it from one iteration to the next.
/// A block that reads a place first of all takes it from its edges in the same
/// way if at most one of them does not know it. That one reads it instead.
/// A cold way to a join in a loop reads again what it lost, the others still
/// know and that loop reads.
final class _KnownReads(final MirFunction _source) {
  late final _graph = _LoopGraph(_source);
  late final _loops = _Loops(_graph, _source.dominators);
  late final _kinds = _readAgain(_source);
  final aliases = <ValueId, ValueId>{};
  final _out = <BlockId, _Known>{};
  final _parameters = <BlockId, Map<_Place, ValueId>>{};

  /// The reads that blocks make for a parameter of the only one that follows.
  final _ahead = <BlockId, List<(ValueId, MirOp)>>{};

  /// When each new object was made.
  final _made = <ValueId, int>{};
  late var _next = _source.valueLimit;
  var _time = 0;

  /// The function with those parameters. Its reads are yet to be replaced.
  late final body = _parameters.isEmpty
      ? _source
      : _source.withBlocks([
          for (final b in _source.blocks)
            b.changed(
              parameters: [...b.parameters, ...?_parameters[b.id]?.values],
              definitions: [
                ...b.definitions,
                for (final (v, op)
                    in _ahead[b.id] ?? const <(ValueId, MirOp)>[])
                  if (_passed(b, v)) (v, op),
              ],
              end: _passing(b),
            ),
        ]);

  this {
    if (_kinds.isEmpty) return;
    if (_loops.dominators.loops.isNotEmpty || _meetsAgain()) {
      _follow(propose: true);
      // Losing one parameter can only lose others.
      while (_retract()) {
        _follow(propose: false);
      }
      _dropUnused();
    }
  }

  /// Whether something reads a place that is also read or stored elsewhere.
  /// Without a loop, only that can lead to a value that another read has.
  bool _meetsAgain() {
    final met = <_Place>{};
    for (final b in _source.blocks) {
      for (final (_, op) in b.definitions) {
        final kind = _PlaceKind.used(op);
        if (kind == null || !_kinds.contains(kind)) continue;
        final place = switch (op) {
          WriteField(:final receiver, :final field) => _Place(
            receiver,
            field: field,
          ),
          WriteElement(:final array, :final index) => _Place(
            array,
            index: index,
          ),
          _ => switch (_readPlace(op)) {
            _Place(:final owner, :final field, :final index) => _Place(
              owner,
              field: field,
              index: index,
            ),
            null => null,
          },
        };
        if (place != null && !met.add(place)) return true;
      }
    }
    return false;
  }

  ValueId _use(ValueId v) => aliases[v] ?? v;

  _Place _named(_Place p) {
    final _Place(:owner, :index) = p;
    if (!aliases.containsKey(owner) &&
        (index == null || !aliases.containsKey(index))) {
      return p;
    }
    return _Place(
      _use(owner),
      field: p.field,
      index: index == null ? null : _use(index),
      reference: p.reference,
      span: p.span,
    );
  }

  void _follow({required bool propose}) {
    aliases.clear();
    _out.clear();
    for (final id in _loops.dominators.order) {
      final known = _entering(id, propose);
      for (final (v, op) in _graph.blocks[id]!.definitions) {
        _step(known, v, op);
      }
      for (final (v, op) in _ahead[id] ?? const <(ValueId, MirOp)>[]) {
        known.set(_named(_readPlace(op)!), v, _time++);
      }
      _out[id] = known;
    }
  }

  _Known _entering(BlockId id, bool propose) {
    final sources = _loops.entering(id).toList();
    final known = _Known(_out[sources.firstOrNull?.id]);
    if (sources.length == 1 && _loops.blocks(id).isEmpty) return known;
    final others = [
      for (var i = 1; i < sources.length; i++) _out[sources[i].id],
    ];
    final changes = _loops.blocks(id).isEmpty ? null : _loops.changes(id);
    bool stays(_Place place, ValueId v) =>
        changes?.keeps(place) != false && others.every((o) => o?[place] == v);
    if (propose) {
      if (changes != null) {
        for (final place in known.carried(others, changes, _loops._read)) {
          _carry(id, place);
        }
      }
      final wanted = {
        ..._firstReads(id),
        if (changes == null) ..._lostWhenCold(id, sources),
      };
      for (final MapEntry(key: place, value: op) in wanted.entries) {
        final v = known[place];
        if (_parameters[id]?.containsKey(place) != true &&
            (v == null || !stays(place, v))) {
          _readAhead(id, sources, place, op, changes);
        }
      }
    }
    known.join(others, changes);
    _parameters[id]?.forEach((place, v) => known.set(place, v, _time++));
    return known;
  }

  void _carry(BlockId id, _Place place) {
    final parameter = ValueId(_next++);
    (_parameters[id] ??= {})[place] = parameter;
    _loops.homes.put(parameter, id, -1);
  }

  /// What a block reads before anything in it changes the place, of owners
  /// that were there before.
  Map<_Place, MirOp> _firstReads(BlockId id) {
    final definitions = _graph.blocks[id]!.definitions;
    if (!definitions.any((d) => _readPlace(d.$2) != null)) return const {};
    final reads = <_Place, MirOp>{};
    final before = _Changes(_loops);
    bool earlier(ValueId? v) => v == null || _loops.homes.block(v) != id;
    for (final (_, op) in definitions) {
      if (_readPlace(op) case final read? when read.span == null) {
        final place = _named(read);
        if (earlier(place.owner) &&
            earlier(place.index) &&
            earlier(read.owner) &&
            earlier(read.index) &&
            before.keeps(place)) {
          reads.putIfAbsent(place, () => op);
        }
      } else {
        before.add(op);
      }
    }
    return reads;
  }

  /// What all but the only cold one of [sources] know and the innermost loop
  /// around [id] reads. Before the ways part it was known too, so the object
  /// has such a field on each of them.
  Map<_Place, MirOp> _lostWhenCold(
    BlockId id,
    List<BasicBlock<MirOp>> sources,
  ) {
    final usual = [
      for (final b in sources)
        if (!b.cold) ?_out[b.id],
    ];
    final around = _loops.dominators.around(id);
    if (around.isEmpty || usual.isEmpty || usual.length != sources.length - 1) {
      return const {};
    }
    final loop = around.reduce((a, b) => a.length < b.length ? a : b);
    usual.add(_out[_loops.dominators.parent(id)]!);
    return {
      for (final MapEntry(key: place, value: op) in _loops.reads(loop).entries)
        if (usual.every((o) => o[place] != null)) place: op,
    };
  }

  void _readAhead(
    BlockId id,
    List<BasicBlock<MirOp>> sources,
    _Place place,
    MirOp op,
    _Changes? changes,
  ) {
    if (changes != null && changes.keeps(place)) return;
    final missing = [
      for (final b in sources)
        if (_out[b.id]?[place] == null) b,
    ];
    if (missing.length > 1 ||
        changes == null && missing.length == sources.length) {
      return;
    }
    if (missing.singleOrNull case final before?) {
      if (before.end is! Jump || _out[before.id] == null) return;
      final v = ValueId(_next++);
      _loops.homes.put(v, before.id, before.definitions.length);
      (_ahead[before.id] ??= []).add((v, op));
      _out[before.id]!.set(place, v, _time++);
    }
    _carry(id, place);
  }

  void _step(_Known known, ValueId v, MirOp op) {
    final kind = _PlaceKind.used(op);
    final isFollowed = kind != null && _kinds.contains(kind);
    if (_readPlace(op) case final read?) {
      if (!isFollowed) return;
      final place = _named(read);
      if (known[place] case final first?) {
        aliases[v] = first;
      } else {
        known.set(place, v, _time++);
      }
      return;
    }
    if (op is NewInstance) _made[v] = _time;
    final made = op is WriteField ? _made[op.receiver] : null;
    known.pass(op, _loops, made);
    if (!isFollowed) return;
    final (place, value) = switch (op) {
      WriteField(
        :final receiver,
        :final field,
        :final value,
        :final reference,
      ) =>
        (_Place(receiver, field: field, reference: reference), value),
      WriteElement(
        :final array,
        :final index,
        :final value,
        :final reference,
      ) =>
        (_Place(array, index: index, reference: reference), value),
      _ => (null, null),
    };
    if (place != null) known.set(_named(place), _use(value!), _time++);
  }

  bool _retract() {
    var changed = false;
    for (final MapEntry(key: header, value: places) in _parameters.entries) {
      final before = places.length;
      final sources = _graph.incoming[header]!;
      places.removeWhere(
        (place, _) => sources.any((b) => _out[b.id]![place] == null),
      );
      changed |= places.length != before;
    }
    return changed;
  }

  void _dropUnused() {
    final used = <ValueId>{}, pending = aliases.values.toList();
    final homes = {
      for (final MapEntry(key: header, value: places) in _parameters.entries)
        for (final MapEntry(key: place, value: id) in places.entries)
          id: (header, place),
    };
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      if (homes[v] case (final header, final place)? when used.add(v)) {
        pending.addAll(
          _graph.incoming[header]!.map((b) => _out[b.id]![place]!),
        );
      }
    }
    for (final places in _parameters.values) {
      places.removeWhere((_, id) => !used.contains(id));
    }
    _parameters.removeWhere((_, places) => places.isEmpty);
  }

  /// Whether a parameter takes [v], which [block] reads for it.
  bool _passed(BasicBlock<MirOp> block, ValueId v) =>
      _parameters[block.end.edges.single.block]?.keys.any(
        (place) => _out[block.id]![place] == v,
      ) ??
      false;

  Transfer _passing(BasicBlock<MirOp> block) {
    Edge pass(Edge edge) => switch (_parameters[edge.block]) {
      final places? => Edge(edge.block, [
        ...edge.arguments,
        for (final place in places.keys) _out[block.id]![place]!,
      ]),
      null => edge,
    };
    return block.end.mapEdges(pass);
  }
}

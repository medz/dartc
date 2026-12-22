part of '../dartc_optimize.dart';

/// A field, an array element, or with neither the class of the owner. A guard
/// can leave a read of one class in a path of another, whose field in the same
/// slot is not a reference. Only a reference read is a root.
typedef _Place = ({ValueId owner, int? field, ValueId? index, bool reference});

_Place? _readPlace(MirOp op) => switch (op) {
  ReadField(:final receiver, :final field, :final reference) => (
    owner: receiver,
    field: field,
    index: null,
    reference: reference,
  ),
  ReadElement(:final array, :final index, :final reference) => (
    owner: array,
    field: null,
    index: index,
    reference: reference,
  ),
  ClassTag(:final receiver) => (
    owner: receiver,
    field: null,
    index: null,
    reference: false,
  ),
  _ => null,
};

/// What some operations can change. Different values can name one object,
/// so a store changes the same field of every owner. An element of an array
/// is never a field of an instance.
final class _Changes() {
  final _fields = <int>{}, _read = <int>{};
  bool _elements = false, _all = false;

  void add(MirOp op) {
    switch (op) {
      case WriteField(:final field):
        _fields.add(field);
      case WriteElement():
        _elements = true;
      // The collector may clear a weak field at any allocation.
      case NewByteList() || NewArray():
        _all = true;
      case ReadField(:final field):
        _read.add(field);
      case ReadElement() ||
          ClassTag() ||
          ValueTag() ||
          FromGeneral() ||
          StringLength() ||
          ByteListOp():
        break;
      default:
        _all |= !_arithmetic(op);
    }
  }

  bool keeps(_Place place) =>
      !_all &&
      !(place.index != null ? _elements : _fields.contains(place.field));
}

/// The loops of a function by header. Every path into a loop enters its
/// header, so what the loop keeps has the same value on each iteration.
final class _Loops(final _LoopGraph graph, final Dominators<MirOp> dominators) {
  final _blocks = <BlockId, Set<BlockId>>{};
  final _changes = <BlockId, _Changes>{};

  bool _returns(BlockId header, BasicBlock<MirOp> from) =>
      dominators.reaches(from.id) && dominators.dominates(header, from.id);

  Iterable<BasicBlock<MirOp>> entering(BlockId block) =>
      (graph.incoming[block] ?? const []).where((b) => !_returns(block, b));

  /// The blocks of the loop at [header], or none if it heads no loop.
  Set<BlockId> blocks(BlockId header) => _blocks.putIfAbsent(header, () {
    final pending = [
      for (final b in graph.incoming[header] ?? const <BasicBlock<MirOp>>[])
        if (_returns(header, b)) b.id,
    ];
    if (pending.isEmpty) return const {};
    final inside = {header};
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (inside.add(id)) {
        pending.addAll(graph.incoming[id]!.map((b) => b.id));
      }
    }
    return inside;
  });

  _Changes changes(BlockId header) => _changes.putIfAbsent(header, () {
    final result = _Changes();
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
/// such a field, a parameter carries the field from one iteration to the next.
final class _KnownReads(final MirFunction _source) {
  late final _graph = _LoopGraph(_source);
  late final _loops = _Loops(_graph, Dominators(_source.blocks));
  final aliases = <ValueId, ValueId>{};
  final _out = <BlockId, Map<_Place, ValueId>>{};
  final _parameters = <BlockId, Map<_Place, ValueId>>{};
  late var _next = _source.valueLimit;

  /// The function with those parameters. Its reads are yet to be replaced.
  late final body = _parameters.isEmpty
      ? _source
      : _source.withBlocks([
          for (final b in _source.blocks)
            BasicBlock(
              b.id,
              [...b.parameters, ...?_parameters[b.id]?.values],
              b.definitions,
              _passing(b),
              cold: b.cold,
            ),
        ]);

  this {
    if (_source.blocks.any(
      (b) => b.definitions.any((d) => _readPlace(d.$2) != null),
    )) {
      _follow(propose: true);
      // Losing one parameter can only lose others.
      while (_retract()) {
        _follow(propose: false);
      }
      _dropUnused();
    }
  }

  ValueId _use(ValueId v) => aliases[v] ?? v;

  _Place _named(_Place p) => (
    owner: _use(p.owner),
    field: p.field,
    index: switch (p.index) {
      final index? => _use(index),
      null => null,
    },
    reference: p.reference,
  );

  void _follow({required bool propose}) {
    aliases.clear();
    _out.clear();
    for (final id in _loops.dominators.order) {
      final known = _entering(id, propose);
      for (final (v, op) in _graph.blocks[id]!.definitions) {
        _step(known, v, op);
      }
      _out[id] = known;
    }
  }

  Map<_Place, ValueId> _entering(BlockId id, bool propose) {
    final sources = _loops.entering(id).toList();
    final known = {...?_out[sources.firstOrNull?.id]};
    final others = [for (final b in sources.skip(1)) _out[b.id]];
    if (_loops.blocks(id).isEmpty) {
      known.removeWhere((place, v) => others.any((o) => o?[place] != v));
      return known;
    }
    final changes = _loops.changes(id);
    if (propose) {
      for (final place in known.keys) {
        if (!changes.keeps(place) &&
            changes._read.contains(place.field) &&
            others.every((o) => o?.containsKey(place) ?? false)) {
          (_parameters[id] ??= {})[place] = ValueId(_next++);
        }
      }
    }
    known.removeWhere(
      (place, v) => !changes.keeps(place) || others.any((o) => o?[place] != v),
    );
    return known..addAll(_parameters[id] ?? const {});
  }

  void _step(Map<_Place, ValueId> known, ValueId v, MirOp op) {
    if (_readPlace(op) case final place?) {
      final first = known.putIfAbsent(_named(place), () => v);
      if (first != v) aliases[v] = first;
      return;
    }
    if (known.isNotEmpty) {
      final change = _Changes()..add(op);
      known.removeWhere((place, _) => !change.keeps(place));
    }
    final (place, value) = switch (op) {
      WriteField(
        :final receiver,
        :final field,
        :final value,
        :final reference,
      ) =>
        (
          (owner: receiver, field: field, index: null, reference: reference),
          value,
        ),
      WriteElement(
        :final array,
        :final index,
        :final value,
        :final reference,
      ) =>
        (
          (owner: array, field: null, index: index, reference: reference),
          value,
        ),
      _ => (null, null),
    };
    if (place != null) known[_named(place)] = _use(value!);
  }

  bool _retract() {
    var changed = false;
    for (final MapEntry(key: header, value: places) in _parameters.entries) {
      final before = places.length;
      final sources = _graph.incoming[header]!;
      places.removeWhere(
        (place, _) => sources.any((b) => !_out[b.id]!.containsKey(place)),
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

  Transfer _passing(BasicBlock<MirOp> block) {
    Edge pass(Edge edge) => switch (_parameters[edge.block]) {
      final places? => Edge(edge.block, [
        ...edge.arguments,
        for (final place in places.keys) _out[block.id]![place]!,
      ]),
      null => edge,
    };
    return switch (block.end) {
      Jump(:final edge) => Jump(pass(edge)),
      Branch(:final condition, :final yes, :final no) => Branch(
        condition,
        pass(yes),
        pass(no),
      ),
      final end => end,
    };
  }
}

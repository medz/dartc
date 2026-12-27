part of '../dartc_optimize.dart';

/// Passes the fields of an object in its place to a block that only reads them,
/// if it is made on each way there and nothing else can change them. The sum of
/// a loop is then no new object on each trip. What follows the loop has one that
/// is made where the loop ends.
MirFunction _passFields(MirFunction body) {
  final passed = _PassedObjects(body);
  return passed.parameters.isEmpty ? body : passed.build();
}

final class _PassedObjects(final MirFunction body) {
  /// The parameters to replace, each with those for its fields that something
  /// reads.
  final parameters = <ValueId, Map<int, ValueId>>{};

  /// The block of each new object and what that writes to its fields.
  final _made = <ValueId, (BlockId, Map<int, ValueId>)>{};
  late final _arguments = body.arguments;

  /// The fields that nothing writes, by the block of the object.
  final _empty = <BlockId, List<(ValueId, MirOp)>>{};
  late var _next = body.valueLimit;

  /// The parameters that something needs as an object after their loop, each
  /// with what makes one.
  final _last = <ValueId, NewInstance?>{};

  /// What has to stay an object.
  final _refused = <ValueId>{};

  /// What writes the fields of each object.
  final _stores = <ValueId, List<WriteField>>{};
  late final _ends = _LoopEnds(body);
  late final _homes = {
    for (final b in body.blocks)
      for (final p in b.parameters) p: b.id,
  };

  this {
    _find();
    if (parameters.isNotEmpty) _readFields();
  }

  void _find() {
    for (final b in body.blocks) {
      for (final (id, op) in b.definitions) {
        if (op is NewInstance) _made[id] = (b.id, {});
      }
    }
    if (_made.isEmpty) return;
    for (final p in _alwaysOf(body, _made)) {
      parameters[p] = {};
    }
    if (parameters.isEmpty) return;
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case ReadField(weak: false) || IsNull():
            break;
          case ClassTag(:final receiver):
            if (!_made.containsKey(receiver)) _use(receiver, b.id);
          case final WriteField op &&
              WriteField(:final receiver, :final field, :final value):
            _use(value, b.id);
            (_stores[receiver] ??= []).add(op);
            final made = _made[receiver];
            made?.$1 == b.id ? made!.$2[field] = value : _refused.add(receiver);
          default:
            for (final v in op.inputs) {
              _use(v, b.id);
            }
        }
      }
      switch (b.end) {
        case Return(:final inputs):
          for (final v in inputs) {
            _use(v, b.id);
          }
        case Branch(:final condition):
          _use(condition, b.id);
        case Jump() || Catch() || Stop() || Unreachable():
          break;
      }
    }
    _settle();
  }

  /// [block] needs [v] as an object.
  void _use(ValueId v, BlockId block) {
    parameters.containsKey(v) && _ends.follows(v, block)
        ? _last[v] = null
        : _refused.add(v);
  }

  /// Leaves only the parameters whose fields can take their place.
  void _settle() {
    final blocks = body.blockTable;
    for (var count = -1; count != _refused.length + _last.length;) {
      count = _refused.length + _last.length;
      _refused.forEach(_made.remove);
      final kept = _alwaysOf(body, _made, except: _refused);
      parameters.removeWhere((p, _) => !kept.contains(p));
      for (final b in body.blocks) {
        for (final e in b.end.edges) {
          for (final (i, p) in blocks[e.block]!.parameters.indexed) {
            final v = e.arguments[i];
            if (!parameters.containsKey(p)) {
              _use(v, b.id);
            } else if (_last.containsKey(v) && _ends.follows(v, b.id)) {
              // The fields it had may not be those of the object any more.
              _refused.add(v);
            }
          }
        }
      }
      if (_refused.length + _last.length != count) continue;
      _last.updateAll(
        (p, _) => parameters.containsKey(p) && _isApart(p) ? _likeAll(p) : null,
      );
      _refused.addAll([
        for (final MapEntry(key: p, value: op) in _last.entries)
          if (op == null) p,
      ]);
    }
    _last.removeWhere((p, _) => !parameters.containsKey(p));
  }

  /// Whether the object that is made where the loop of [parameter] ends can take
  /// the place of the one there: nothing that follows knows that by another
  /// name. What follows may change it, or ask whether two are the same.
  bool _isApart(ValueId parameter) {
    final end = _ends.of(parameter)!, makes = _makes(parameter);
    final others = [
      ...makes,
      for (final p in parameters.keys)
        if (p != parameter && _makes(p).any(makes.contains)) p,
    ];
    return !others.any((v) => _isReadAfter(end, v));
  }

  /// Whether a block that [end] leads to reads [value] as it was at [end].
  bool _isReadAfter(BlockId end, ValueId value) {
    final readers = body.readers[value] ?? const <BlockId>{};
    final home = _made[value]?.$1 ?? _homes[value];
    final seen = {home}, pending = [end];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (readers.contains(id)) return true;
      for (final Edge(:block) in body.blockTable[id]!.end.edges) {
        if (seen.add(block)) pending.add(block);
      }
    }
    return false;
  }

  /// What makes one of the objects that [parameter] can be, or null if they are
  /// not all of one class.
  NewInstance? _likeAll(ValueId parameter) {
    final made = [
      for (final v in _makes(parameter)) body.operations[v] as NewInstance,
    ];
    final op = made.firstOrNull;
    final alike = made.every(
      (m) =>
          m.classTag == op?.classTag &&
          m.fields == op?.fields &&
          m.storage == op?.storage &&
          m.traced.isEmpty,
    );
    return alike ? op : null;
  }

  /// The new objects that [parameter] can be.
  Set<ValueId> _makes(ValueId parameter) {
    final seen = {parameter}, pending = [parameter], makes = <ValueId>{};
    while (pending.isNotEmpty) {
      for (final v in _arguments[pending.removeLast()]!) {
        if (!seen.add(v)) continue;
        if (_made.containsKey(v)) {
          makes.add(v);
        } else {
          pending.add(v);
        }
      }
    }
    return makes;
  }

  /// What writes each field that an object which [parameter] can be has got.
  Map<int, WriteField> _writes(ValueId parameter) {
    final writes = <int, WriteField>{};
    for (final v in _makes(parameter)) {
      for (final op in _stores[v] ?? const <WriteField>[]) {
        if (op.reference) writes[op.field] = op;
        writes[op.field] ??= op;
      }
    }
    return writes;
  }

  /// A field that one block reads has to come from those before it.
  void _readFields() {
    final pending = [
      for (final b in body.blocks)
        for (final (_, op) in b.definitions)
          if (op case ReadField(:final receiver, :final field)
              when parameters.containsKey(receiver))
            _Asked(receiver, field, op.reference),
      for (final p in _last.keys)
        for (final op in _writes(p).values) _Asked(p, op.field, op.reference),
    ];
    while (pending.isNotEmpty) {
      final _Asked(parameter: p, :field, :reference) = pending.removeLast();
      if (parameters[p]!.containsKey(field)) continue;
      parameters[p]![field] = ValueId(_next++);
      for (final v in _arguments[p]!) {
        if (_made[v] case (final block, final written)?) {
          written.putIfAbsent(field, () {
            final empty = ValueId(_next++);
            final op = reference ? NullLiteral() : IntLiteral(0);
            (_empty[block] ??= []).add((empty, op));
            return empty;
          });
        } else {
          pending.add(_Asked(v, field, reference));
        }
      }
    }
  }

  MirFunction build() {
    final blocks = body.blockTable, aliases = <ValueId, ValueId>{};
    final made = <BlockId, List<(ValueId, MirOp)>>{};
    for (final MapEntry(key: p, value: op) in _last.entries) {
      final object = aliases[p] = ValueId(_next++);
      (made[_ends.of(p)!] ??= []).addAll([
        (object, op!),
        for (final MapEntry(key: field, value: write) in _writes(p).entries)
          (
            ValueId(_next++),
            WriteField(
              object,
              field,
              parameters[p]![field]!,
              reference: write.reference,
              size: write.size,
              isUpper: write.isUpper,
            ),
          ),
      ]);
    }
    MirOp? read(BlockId block, ValueId id, MirOp op) {
      switch (op) {
        // Something may have written to the object since it was made.
        case ReadField(:final receiver)
            when _last.containsKey(receiver) && _ends.follows(receiver, block):
          return op;
        case ReadField(:final receiver, :final field)
            when parameters.containsKey(receiver):
          aliases[id] = parameters[receiver]![field]!;
          return null;
        case IsNull(:final value) when parameters.containsKey(value):
          return IntLiteral(0);
        default:
          return op;
      }
    }

    Edge pass(Edge edge) => Edge(edge.block, [
      for (final (i, p) in blocks[edge.block]!.parameters.indexed)
        if (parameters[p] case final fields?)
          for (final field in fields.keys)
            (parameters[edge.arguments[i]] ??
                _made[edge.arguments[i]]!.$2)[field]!
        else
          edge.arguments[i],
    ]);
    final passed = body.withBlocks([
      for (final b in body.blocks)
        b.changed(
          parameters: [
            for (final p in b.parameters) ...parameters[p]?.values ?? [p],
          ],
          definitions: [
            ...?made[b.id],
            ...?_empty[b.id],
            for (final (id, op) in b.definitions)
              if (read(b.id, id, op) case final kept?) (id, kept),
          ],
          end: b.end.mapEdges(pass),
        ),
    ]);
    return _substitute(passed, const {}, _next, aliases: aliases);
  }
}

/// The parameters of the blocks of [body] that have one of [made] on every way.
Set<ValueId> _alwaysOf(
  MirFunction body,
  Map<ValueId, Object?> made, {
  Set<ValueId> except = const {},
}) {
  final arguments = body.arguments;
  final always = {
    for (final b in body.blocks)
      for (final p in b.parameters)
        if (arguments[p] != null && !except.contains(p)) p,
  };
  for (var count = -1; count != always.length;) {
    count = always.length;
    always.removeWhere(
      (p) => !arguments[p]!.every(
        (v) => made.containsKey(v) || always.contains(v),
      ),
    );
  }
  return always;
}

/// Where the loops end whose headers have parameters that something reads later.
final class _LoopEnds(final MirFunction body) {
  late final _tree = body.dominators;
  late final _headers = {
    for (final b in body.blocks.skip(1))
      if (_tree.loops.containsKey(b.id))
        for (final p in b.parameters) p: b.id,
  };
  final _ends = <ValueId, BlockId?>{};
  late final _hasLoops = _hasLoop(body);

  /// Whether [block] comes only after the loop that gives [parameter] a value
  /// on each trip.
  bool follows(ValueId parameter, BlockId block) =>
      _hasLoops &&
      switch (of(parameter)) {
        final end? => _tree.dominates(end, block),
        null => false,
      };

  /// The block that only the loop of [parameter] leads to, if all that reads
  /// the parameter after the loop comes after that.
  BlockId? of(ValueId parameter) => _ends.putIfAbsent(parameter, () {
    final loop = _tree.loops[_headers[parameter]];
    if (loop == null) return null;
    final later = {
      for (final b in body.readers[parameter] ?? const <BlockId>{})
        if (!loop.contains(b)) b,
    };
    if (later.isEmpty) return null;
    for (final id in loop) {
      for (final Edge(:block) in body.blockTable[id]!.end.edges) {
        if (!loop.contains(block) &&
            body.incoming[block]!.every((b) => loop.contains(b.id)) &&
            later.every((b) => _tree.dominates(block, b))) {
          return block;
        }
      }
    }
    return null;
  });
}

/// A field of what [parameter] refers to that has to come with it.
final class _Asked(
  final ValueId parameter,
  final int field,
  final bool reference,
);

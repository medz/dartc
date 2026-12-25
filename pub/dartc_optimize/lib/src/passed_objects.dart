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
  late final _arguments = _LoopGraph(body).arguments;

  /// The fields that nothing writes, by the block of the object.
  final _empty = <BlockId, List<(ValueId, MirOp)>>{};
  late var _next = body.valueLimit;

  /// The parameters that something needs as an object after their loop, each
  /// with what makes one.
  final _last = <ValueId, NewInstance?>{};

  /// What writes the fields of each object.
  final _stores = <ValueId, List<WriteField>>{};
  late final _ends = _LoopEnds(body);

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
    for (final p in _alwaysOf(_arguments, _made)) {
      parameters[p] = {};
    }
    if (parameters.isEmpty) return;
    final blocks = body.blockTable, refused = <ValueId>{};
    void use(ValueId v, BlockId block) {
      if (!parameters.containsKey(v)) {
        refused.add(v);
      } else if (_ends.follows(v, block)) {
        _last[v] = null;
      } else {
        refused.add(v);
      }
    }

    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case ReadField(weak: false) || IsNull():
            break;
          case ClassTag(:final receiver):
            if (!_made.containsKey(receiver)) use(receiver, b.id);
          case final WriteField op &&
              WriteField(:final receiver, :final field, :final value):
            use(value, b.id);
            (_stores[receiver] ??= []).add(op);
            final made = _made[receiver];
            made?.$1 == b.id ? made!.$2[field] = value : refused.add(receiver);
          default:
            for (final v in op.inputs) {
              use(v, b.id);
            }
        }
      }
      switch (b.end) {
        case Return(:final inputs):
          for (final v in inputs) {
            use(v, b.id);
          }
        case Branch(:final condition):
          use(condition, b.id);
        case Jump() || Catch() || Stop() || Unreachable():
          break;
      }
    }
    for (var count = -1; count != refused.length;) {
      count = refused.length;
      refused.forEach(_made.remove);
      final kept = _alwaysOf(_arguments, _made, except: refused);
      parameters.removeWhere((p, _) => !kept.contains(p));
      for (final b in body.blocks) {
        for (final e in b.end.edges) {
          for (final (i, p) in blocks[e.block]!.parameters.indexed) {
            if (!parameters.containsKey(p)) use(e.arguments[i], b.id);
          }
        }
      }
      if (refused.length != count) continue;
      _last.updateAll((p, _) => parameters.containsKey(p) ? _likeAll(p) : null);
      refused.addAll([
        for (final MapEntry(key: p, value: op) in _last.entries)
          if (op == null) p,
      ]);
    }
    _last.removeWhere((p, _) => !parameters.containsKey(p));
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
          m.storage == op?.storage,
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
            (receiver, field, op.reference),
      for (final p in _last.keys)
        for (final op in _writes(p).values) (p, op.field, op.reference),
    ];
    while (pending.isNotEmpty) {
      final (p, field, reference) = pending.removeLast();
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
          pending.add((v, field, reference));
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
            ),
          ),
      ]);
    }
    MirOp? read(ValueId id, MirOp op) {
      switch (op) {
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
              if (read(id, op) case final kept?) (id, kept),
          ],
          end: b.end.mapEdges(pass),
        ),
    ]);
    return _substitute(passed, const {}, _next, aliases: aliases);
  }
}

/// The parameters that have one of [made] on every way, by the [arguments] that
/// the ways pass for each.
Set<ValueId> _alwaysOf(
  Map<ValueId, List<ValueId>> arguments,
  Map<ValueId, Object?> made, {
  Set<ValueId> except = const {},
}) {
  final always = arguments.keys.toSet()..removeAll(except);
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

  /// Whether [block] comes only after the loop that gives [parameter] a value
  /// on each trip.
  bool follows(ValueId parameter, BlockId block) => switch (of(parameter)) {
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

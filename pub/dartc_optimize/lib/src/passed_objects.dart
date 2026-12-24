part of '../dartc_optimize.dart';

/// Passes the fields of an object in its place to a block that only reads them,
/// if it is made on each way there and nothing else can change them. The sum of
/// a loop is then no new object on each trip.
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
    for (final b in body.blocks.skip(1)) {
      for (final p in b.parameters) {
        if (_arguments.containsKey(p)) parameters[p] = {};
      }
    }
    final refused = <ValueId>{};
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case ReadField(weak: false) || IsNull():
            break;
          case ClassTag(:final receiver):
            if (!_made.containsKey(receiver)) refused.add(receiver);
          case WriteField(:final receiver, :final field, :final value):
            refused.add(value);
            final made = _made[receiver];
            made?.$1 == b.id ? made!.$2[field] = value : refused.add(receiver);
          default:
            refused.addAll(op.inputs);
        }
      }
      switch (b.end) {
        case Return(:final inputs):
          refused.addAll(inputs);
        case Branch(:final condition):
          refused.add(condition);
        case Jump() || Catch() || Stop() || Unreachable():
          break;
      }
    }
    refused.forEach(_refuse);
    bool isKnown(ValueId v) =>
        parameters.containsKey(v) || _made.containsKey(v);
    for (var count = -1; count != parameters.length + _made.length;) {
      count = parameters.length + _made.length;
      for (final MapEntry(key: p, value: values) in _arguments.entries) {
        if (!values.every(isKnown)) _refuse(p);
        if (!parameters.containsKey(p)) values.forEach(_refuse);
      }
    }
  }

  void _refuse(ValueId value) {
    parameters.remove(value);
    _made.remove(value);
  }

  /// A field that one block reads has to come from those before it.
  void _readFields() {
    final pending = [
      for (final b in body.blocks)
        for (final (_, op) in b.definitions)
          if (op case ReadField(:final receiver, :final field)
              when parameters.containsKey(receiver))
            (receiver, field, op.reference),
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

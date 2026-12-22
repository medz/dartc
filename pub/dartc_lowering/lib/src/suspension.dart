part of '../dartc_lowering.dart';

// The fields of an activation before the values that it keeps. Only one
// that suspends has a state: the number of the [Suspend] it stopped at.
const _resumeField = 0, _stateField = 1;

/// Splits each body that an [Activate] names at its suspensions. What goes
/// on is one function of the activation and of what the resumer passes. It
/// starts with a choice by the state, then reads from the activation what
/// the rest of the body uses.
///
/// [layouts] gets the fields that the collector follows, by class tag.
Map<Declaration, MirFunction> splitSuspensions(
  Map<Declaration, MirFunction> bodies,
  Map<int, InstanceEdges> layouts,
) {
  final activated = {
    for (final body in bodies.values)
      for (final block in body.blocks)
        for (final (_, op) in block.definitions)
          if (op case Activate(:final target, :final classTag))
            target: classTag,
  };
  if (activated.isEmpty) return bodies;
  final splits = {
    for (final MapEntry(key: id, value: tag) in activated.entries)
      id: _Split(bodies[id]!, tag),
  };
  for (final split in splits.values) {
    layouts[split.classTag] = (strong: split.references, weak: null);
  }
  return bodies.map((id, body) {
    final whole = splits[id]?.resumed ?? body;
    return MapEntry(id, _activations(whole, splits));
  });
}

/// Writes out each [Activate] in [body].
MirFunction _activations(MirFunction body, Map<Declaration, _Split> splits) {
  if (!body.blocks.any((b) => b.definitions.any((d) => d.$2 is Activate))) {
    return body;
  }
  var next = body.valueLimit;
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    final definitions = <(ValueId, MirOp)>[];
    for (final (id, op) in b.definitions) {
      if (op is! Activate) {
        definitions.add((id, op));
        continue;
      }
      final split = splits[op.target]!;
      void write(int field, ValueId value, {bool reference = false}) =>
          definitions.add((
            ValueId(next++),
            WriteField(
              id,
              field,
              value,
              reference: reference,
              size: split.size,
            ),
          ));
      final entry = ValueId(next++), start = ValueId(next++);
      definitions
        ..add((id, NewInstance(op.classTag, split.size, storage: .heap)))
        ..add((entry, FunctionReference(op.target)));
      write(_resumeField, entry);
      if (split.suspends) {
        definitions.add((start, IntLiteral(0)));
        write(_stateField, start);
      }
      for (final (i, value) in op.arguments.indexed) {
        if (split.slots[split.body.parameters[i]] case final slot?) {
          write(slot, value, reference: split.references.contains(slot));
        }
      }
    }
    blocks.add(
      BasicBlock(b.id, b.parameters, definitions, b.end, cold: b.cold),
    );
  }
  return body.withBlocks(blocks);
}

/// Where a body goes on after a [Suspend]: at [block], where [passed] is the
/// reference from the resumer. [kept] is what the rest of the body uses.
typedef _Resumption = ({
  BlockId from,
  BlockId block,
  ValueId value,
  ValueId passed,
  Set<ValueId> kept,
});

final class _Split(final MirFunction body, final int classTag) {
  late final _ops = body.indexDefinitions();
  late final _references = body.references;
  late var _nextValue = body.valueLimit;
  late var _nextBlock = body.blockLimit;

  /// The blocks of the body, each of which ends at a suspension if it has
  /// one. The graph has no edge for that.
  final _blocks = <BasicBlock<MirOp>>[];
  final _resumptions = <_Resumption>[];
  final _live = <BlockId, Set<ValueId>>{};

  /// The field of each value that the activation keeps.
  final slots = <ValueId, int>{};

  /// The arguments whose fields never change.
  final _fixed = <ValueId>{};

  /// The fields that hold references. One field never holds both kinds.
  final references = <int>[];
  late final int size;

  bool get suspends => _resumptions.isNotEmpty;

  /// The last parameter, if every resumer passes the same for it.
  late final ValueId? _resumer =
      _ops.values.any((op) => op is Suspend && op.toOne)
      ? body.parameters.last
      : null;

  ValueId get _value => ValueId(_nextValue++);
  BlockId get _label => BlockId(_nextBlock++);

  this {
    body.blocks.forEach(_cut);
    _flow();
    _place();
  }

  void _cut(BasicBlock<MirOp> block) {
    var id = block.id, parameters = block.parameters;
    var definitions = <(ValueId, MirOp)>[];
    for (final (value, op) in block.definitions) {
      if (op is! Suspend) {
        definitions.add((value, op));
        continue;
      }
      final next = _label;
      _resumptions.add((
        from: id,
        block: next,
        value: op.value,
        passed: value,
        kept: {},
      ));
      _blocks.add(
        BasicBlock(
          id,
          parameters,
          definitions,
          Return(op.value),
          cold: block.cold,
        ),
      );
      (id, parameters, definitions) = (next, const [], []);
    }
    _blocks.add(
      BasicBlock(id, parameters, definitions, block.end, cold: block.cold),
    );
  }

  /// Whether [value] is made again where it is used, since that reads and
  /// changes nothing. What lies in a frame has to be.
  bool _isRepeated(ValueId value) => switch (_ops[value]) {
    CellOp() || NewInstance() => false,
    final op? =>
      op.effects.reads.isEmpty &&
          op.effects.writes.isEmpty &&
          !op.effects.collects &&
          !op.effects.calls &&
          (op.inputs.isEmpty || op.effects.result == .frame),
    null => false,
  };

  /// Finds what each block reads from others, then what each resumption
  /// needs. The sets only grow, so the iteration ends.
  void _flow() {
    final made = {
      for (final b in _blocks)
        b.id: {
          ...b.parameters,
          for (final (id, _) in b.definitions) id,
          ?_resumer,
        },
    };
    final after = {for (final r in _resumptions) r.from: r};
    for (final b in _blocks) {
      _live[b.id] = {
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      }.difference(made[b.id]!);
    }
    for (var changed = true; changed;) {
      changed = false;
      for (final b in _blocks.reversed) {
        final live = _live[b.id]!, size = live.length;
        final resumption = after[b.id];
        final needed = [
          for (final edge in b.end.edges) ..._live[edge.block]!,
          if (resumption != null)
            for (final v in _live[resumption.block]!)
              if (v != resumption.passed) ..._sources(v),
        ];
        live.addAll(needed.where((v) => !made[b.id]!.contains(v)));
        changed |= live.length != size;
      }
    }
    for (final r in _resumptions) {
      for (final v in _live[r.block]!) {
        if (v != r.passed) r.kept.addAll(_sources(v));
      }
    }
  }

  /// The values to keep so that [value] is there after a suspension.
  Iterable<ValueId> _sources(ValueId value) =>
      _isRepeated(value) ? _ops[value]!.inputs.expand(_sources) : [value];

  /// Gives a field to each argument and to each value that a suspension
  /// has to keep. Two values share one if no suspension needs both.
  void _place() {
    var next = suspends ? _stateField + 1 : _resumeField + 1;
    int fresh(ValueId value) {
      if (_ops[value]?.effects.result == .frame) {
        throw StateError('A frame does not outlive a suspension: $value');
      }
      if (_references.contains(value)) references.add(next);
      return next++;
    }

    final kept = {for (final r in _resumptions) ...r.kept};
    final shared = <int, Set<ValueId>>{};
    final used = {
      for (final b in _blocks) ...[
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      ],
      for (final r in _resumptions) r.value,
    };
    final entered = _blocks.any(
      (b) => b.end.edges.any((e) => e.block == body.blocks.first.id),
    );
    final arguments = body.parameters.take(body.parameters.length - 1);
    for (final p in arguments.where(used.contains)) {
      slots[p] = fresh(p);
      if (kept.contains(p) && !entered) {
        _fixed.add(p);
      } else {
        shared[slots[p]!] = {p};
      }
    }
    for (final value in kept) {
      if (slots.containsKey(value)) continue;
      final traced = _references.contains(value);
      final slot = shared.keys
          .where(
            (slot) =>
                references.contains(slot) == traced &&
                !shared[slot]!.any(
                  (other) => _resumptions.any(
                    (r) => r.kept.contains(value) && r.kept.contains(other),
                  ),
                ),
          )
          .firstOrNull;
      slots[value] = slot ?? fresh(value);
      (shared[slots[value]!] ??= {}).add(value);
    }
    size = next;
  }

  /// The function that goes on with an activation.
  late final MirFunction resumed = _Resumer(this).build();
}

/// Builds the function that goes on with an activation. A value that a
/// suspension has to keep gets a second name after it. A block that both
/// reach takes the value as a parameter.
final class _Resumer(final _Split split) {
  late final ValueId _activation = split._value, _passed = split._value;
  final _names = <BlockId, Map<ValueId, ValueId>>{};
  final _added = <BlockId, List<ValueId>>{};
  final _repeated = <BlockId, List<(ValueId, MirOp)>>{};

  /// The field that each value read after a suspension comes from.
  final _fields = <ValueId, int>{};
  final _aliases = <ValueId, ValueId>{};

  MirFunction build() {
    if (split._resumer case final resumer?) _aliases[resumer] = _passed;
    for (final r in split._resumptions) {
      _aliases[r.passed] = _passed;
      _read(r);
    }
    _join();
    _dropParameters();
    final body = split.body, signature = body.signature;
    return MirFunction(
      body.declaration,
      [..._entry(), for (final b in split._blocks) _renamed(b)],
      signature: CallSignature(
        references: const {0, 1},
        returnsDouble: signature.returnsDouble,
        returnsReference: signature.returnsReference,
        resultLanes: signature.resultLanes,
      ),
    );
  }

  MirOp _field(int slot) => ReadField(
    _activation,
    slot,
    reference: split.references.contains(slot),
    size: split.size,
  );

  /// Reads what the rest of the body needs at the start of a resumption.
  void _read(_Resumption r) {
    final names = _names[r.block] = {};
    final definitions = _repeated[r.block] = [];
    ValueId name(ValueId value) {
      if (value == r.passed) return _passed;
      if (names[value] case final known?) return known;
      final MirOp op;
      if (split._isRepeated(value)) {
        op = split._ops[value]!.withInputs(name);
      } else {
        op = _field(split.slots[value]!);
      }
      final id = names[value] = split._value;
      if (!split._isRepeated(value)) _fields[id] = split.slots[value]!;
      definitions.add((id, op));
      return id;
    }

    split._live[r.block]!.forEach(name);
  }

  void _join() {
    final byId = {for (final b in split._blocks) b.id: b};
    final crossing = {
      for (final r in split._resumptions) ..._names[r.block]!.keys,
    };
    final reached = <BlockId>{};
    final pending = [for (final r in split._resumptions) r.block];
    while (pending.isNotEmpty) {
      for (final edge in byId[pending.removeLast()]!.end.edges) {
        if (reached.add(edge.block)) pending.add(edge.block);
      }
    }
    for (final id in reached) {
      final added = _added[id] = [
        for (final v in split._live[id]!)
          if (crossing.contains(v)) v,
      ];
      _names[id] = {for (final v in added) v: split._value};
    }
  }

  ValueId _resolve(ValueId value) {
    for (var next = _aliases[value]; next != null; next = _aliases[value]) {
      value = next;
    }
    return value;
  }

  ValueId _name(BlockId block, ValueId value) =>
      _resolve(_names[block]?[value] ?? value);

  /// A parameter that every edge gives the same value is that value.
  void _dropParameters() {
    for (var again = true; again;) {
      again = false;
      final sources = <ValueId, Set<ValueId>>{};
      for (final b in split._blocks) {
        for (final edge in b.end.edges) {
          for (final v in _added[edge.block] ?? const <ValueId>[]) {
            final parameter = _names[edge.block]![v]!;
            if (_aliases.containsKey(parameter)) continue;
            (sources[parameter] ??= {}).add(_name(b.id, v));
          }
        }
      }
      for (final MapEntry(key: parameter, value: from) in sources.entries) {
        final others = {for (final v in from) _resolve(v)}..remove(parameter);
        if (others.length != 1) continue;
        _aliases[parameter] = others.single;
        again = true;
      }
    }
  }

  BasicBlock<MirOp> _renamed(BasicBlock<MirOp> block) {
    final id = block.id;
    ValueId use(ValueId value) => _name(id, value);
    Iterable<ValueId> joined(BlockId block) => [
      for (final v in _added[block] ?? const <ValueId>[])
        if (!_aliases.containsKey(_names[block]![v])) v,
    ];
    final definitions = [
      for (final (value, op) in _repeated[id] ?? const <(ValueId, MirOp)>[])
        (value, op),
      for (final (value, op) in block.definitions) (value, op.withInputs(use)),
    ];
    for (final (i, r) in split._resumptions.indexed) {
      if (r.from == id) _suspend(definitions, i + 1, r.kept, use);
    }
    return BasicBlock(
      id,
      [...block.parameters, for (final v in joined(id)) _names[id]![v]!],
      definitions,
      mapTransfer(block.end, use, (b) => b).mapEdges(
        (e) => Edge(e.block, [
          ...e.arguments,
          for (final v in joined(e.block)) use(v),
        ]),
      ),
      cold: block.cold,
    );
  }

  /// Stores what the activation does not hold yet, and [state].
  void _suspend(
    List<(ValueId, MirOp)> definitions,
    int state,
    Set<ValueId> kept,
    ValueId Function(ValueId) use,
  ) {
    void write(int slot, ValueId value) => definitions.add((
      split._value,
      WriteField(
        _activation,
        slot,
        value,
        reference: split.references.contains(slot),
        size: split.size,
      ),
    ));
    for (final v in kept) {
      final name = use(v), slot = split.slots[v]!;
      if (!split._fixed.contains(v) && _fields[name] != slot) write(slot, name);
    }
    final number = split._value;
    definitions.add((number, IntLiteral(state)));
    write(_stateField, number);
  }

  Iterable<BasicBlock<MirOp>> _entry() {
    final start = split._label, body = split.body;
    final reads = <(ValueId, MirOp)>[
      for (final p in body.parameters.take(body.parameters.length - 1))
        (
          split._value,
          switch (split.slots[p]) {
            final slot? => _field(slot),
            null => NullLiteral(),
          },
        ),
    ];
    final first = Jump(
      Edge(body.blocks.first.id, [for (final (id, _) in reads) id, _passed]),
    );
    final parameters = [_activation, _passed];
    if (!split.suspends) return [BasicBlock(start, parameters, reads, first)];
    final targets = [start, for (final r in split._resumptions) r.block];
    final state = split._value;
    final blocks = <BasicBlock<MirOp>>[];
    void choose(BlockId id, int low, int high, {bool entry = false}) {
      final middle = (low + high) ~/ 2;
      final number = split._value, before = split._value;
      BlockId part(int low, int high) =>
          high - low == 1 ? targets[low] : split._label;
      final below = part(low, middle), above = part(middle, high);
      blocks.add(
        BasicBlock(id, entry ? parameters : const [], [
          if (entry) (state, _field(_stateField)),
          (number, IntLiteral(middle)),
          (before, IntLess(state, number)),
        ], Branch(before, Edge(below), Edge(above))),
      );
      if (middle - low > 1) choose(below, low, middle);
      if (high - middle > 1) choose(above, middle, high);
    }

    choose(split._label, 0, targets.length, entry: true);
    return blocks..add(BasicBlock(start, const [], reads, first));
  }
}

part of '../dartc_optimize.dart';

/// Loops over objects from before them, whose classes no trip changes.
extension DividedLoops on LeafInliner {
  /// Gives small innermost loops of [body] a copy for objects of the usual
  /// class, if all that they call only chooses by that. The copy runs what is
  /// chosen, and one test before the loop finds the way to it.
  MirFunction? _divided(MirFunction body, int maxValues) {
    if (!_seen.add(body.declaration)) return null;
    if (!body.blocks.any((b) => b.definitions.any(_chooses))) return null;
    final loops = body.dominators.loops;
    final calls = <ValueId, MirFunction>{};
    var result = body;
    for (final MapEntry(key: header, value: loop) in loops.entries) {
      if (loop.any((b) => b != header && loops.containsKey(b))) continue;
      result = _Division(this, result, header, loop).build(calls) ?? result;
    }
    if (calls.isEmpty) return null;
    result = _moveBodies(_inOrder(result), calls);
    return result.valueLimit > maxValues ? null : result;
  }

  /// [target] for a first argument of the class [tag], if that leaves little
  /// of it.
  MirFunction? _chosenFor(Declaration target, int tag) =>
      _chosenBodies.putIfAbsent((target, tag), () {
        final body = _leaf(target)?.body;
        if (body == null) return null;
        final object = body.parameters.first;
        final known = body.withBlocks([
          for (final b in body.blocks)
            b.replacing(
              (_, op) => switch (op) {
                ClassTag(:final receiver) when receiver == object => IntLiteral(
                  tag,
                ),
                _ => op,
              },
            ),
        ]).optimize();
        return _sizeOf(known.blocks) > _mostChosen ? null : known;
      });

  /// What [target] gives for an argument of the class [tag], if that is one
  /// number.
  int? _answerFor(Declaration target, int tag) =>
      switch (_chosenFor(target, tag)?.blocks) {
        [BasicBlock(:final definitions, end: Return(:final value))] =>
          switch (definitions.where((d) => d.$1 == value).singleOrNull) {
            (_, IntLiteral(value: final number)) => number,
            _ => null,
          },
        _ => null,
      };

  bool _chooses((ValueId, MirOp) definition) => switch (definition.$2) {
    StaticCall(:final target) => _usual(target) != null,
    _ => false,
  };

  /// The usual class of the first argument of [target], if that is the first
  /// thing it asks for.
  int? _usual(Declaration target) {
    final body = _bodies[target];
    if (body == null || body.blocks.length == 1) return null;
    return switch (body.blocks.first.definitions.firstOrNull) {
      (_, ClassTag(:final receiver, :final usual))
          when receiver == body.parameters.first =>
        usual,
      _ => null,
    };
  }
}

/// A loop of [_body] and what it asks of which objects.
final class _Division(
  final LeafInliner _inliner,
  final MirFunction _body,
  final BlockId _header,
  final Set<BlockId> _loop,
) {
  late final _blocks = [
    for (final b in _body.blocks)
      if (_loop.contains(b.id)) b,
  ];

  /// The usual class of each object.
  final _classes = <ValueId, int>{};

  /// The function with a copy of the loop, whose calls get their bodies from
  /// [calls].
  MirFunction? build(Map<ValueId, MirFunction> calls) {
    final before = _body.incoming[_header]!
        .where((b) => !_loop.contains(b.id))
        .singleOrNull;
    if (before == null || _sizeOf(_blocks) > _most) return null;
    if (!_findClasses() || !_classes.keys.every(_canAsk)) return null;
    if (_classes.entries.any((e) => _isExcluded(e.key, e.value))) return null;
    final chosen = <ValueId, MirFunction>{};
    for (final (id, StaticCall(:target, :arguments)) in _calls) {
      final body = _inliner._chosenFor(target, _classes[arguments.first]!);
      if (body == null) return null;
      chosen[id] = body;
    }
    return _withCopy(before, chosen, calls);
  }

  /// Every call, of which all choose.
  final _calls = <(ValueId, StaticCall)>[];

  bool _findClasses() {
    final inside = {for (final b in _blocks) ..._Slots.definedBy(b)};
    for (final b in _blocks) {
      if (b.cold) continue;
      if (b.end is Catch) return false;
      for (final (id, op) in b.definitions) {
        if (!op.effects.calls && !op.effects.collects) continue;
        if (op is! StaticCall || op.arguments.isEmpty) return false;
        final object = op.arguments.first, usual = _inliner._usual(op.target);
        if (usual == null || inside.contains(object)) return false;
        if ((_classes[object] ??= usual) != usual) return false;
        _calls.add((id, op));
      }
    }
    return _classes.isNotEmpty;
  }

  /// Those that can be null where the loop begins.
  final _nullable = <ValueId>{};

  /// Whether [value] is an object or null where the loop begins.
  bool _canAsk(ValueId value) {
    var isObject = false, isOther = false;
    for (final b in _body.blocks) {
      if (b.end.inputs.contains(value)) isOther = true;
      for (final (_, op) in b.definitions) {
        if (op is IsNull || !op.inputs.contains(value)) continue;
        final asks = switch (op) {
          ClassTag() => true,
          ReadField(:final receiver) => receiver == value,
          StaticCall(:final target, :final arguments) =>
            arguments.first == value && _inliner._usual(target) != null,
          _ => false,
        };
        if (!asks) {
          isOther = true;
        } else if (_body.dominators.dominates(b.id, _header)) {
          isObject = true;
        }
      }
    }
    if (!isObject) _nullable.add(value);
    // A value that something takes as more than that could be a number.
    return isObject || !isOther;
  }

  /// Whether a test before the loop leads elsewhere if [value] has the class
  /// [tag], such as the one that leaves this loop to others.
  bool _isExcluded(ValueId value, int tag) {
    final words = <ValueId, int>{};
    for (final b in _body.blocks) {
      if (!_body.dominators.dominates(b.id, _header)) continue;
      for (final (id, op) in b.definitions) {
        final word = switch (op) {
          IntLiteral(:final value) => value,
          ClassTag(:final receiver) when receiver == value => tag,
          StaticCall(:final target, arguments: [final only])
              when only == value =>
            _inliner._answerFor(target, tag),
          BinaryWord(:final left, :final right) => switch ((
            words[left],
            words[right],
          )) {
            (final a?, final b?) => _Numbers._computed(op, a, b),
            _ => null,
          },
          _ => null,
        };
        if (word != null) words[id] = word;
      }
      if (b.end case Branch(:final condition, :final yes, :final no)) {
        final word = words[condition];
        if (word == null) continue;
        final other = word != 0 ? no : yes;
        if (_body.dominators.dominates(other.block, _header)) return true;
      }
    }
    return false;
  }

  MirFunction _withCopy(
    BasicBlock<MirOp> before,
    Map<ValueId, MirFunction> chosen,
    Map<ValueId, MirFunction> calls,
  ) {
    final values = _Slots(_body);
    for (final b in _blocks) {
      _Slots.definedBy(b).forEach(values.add);
    }
    var free = _body.blockLimit;
    final copies = {for (final b in _blocks) b.id: BlockId(free++)};
    final into = before.end.edges.firstWhere((e) => e.block == _header);
    BasicBlock<MirOp> named(
      BasicBlock<MirOp> b,
      _Names names,
      BlockId id,
      Edge Function(Edge) way,
    ) => names.block(
      id,
      b.parameters.map(names.use),
      [b],
      (use) => mapTransfer(b.end.mapEdges(way), use),
      cold: b.cold,
    );
    final asking = _asking(into, copies[_header]!, values, free);
    _Names renamed(BasicBlock<MirOp> b) {
      final names = _Names(values)..rename(_Slots.definedBy(b));
      for (final (id, _) in b.definitions) {
        if (chosen[id] case final body?) calls[names.use(id)] = body;
      }
      return names;
    }

    return values.settle([
      for (final b in _body.blocks)
        named(
          b,
          _Names(values)..keep(_Slots.definedBy(b)),
          b.id,
          (e) => identical(e, into) ? Edge(asking.first.id) : e,
        ),
      ...asking,
      for (final b in _blocks)
        named(
          b,
          renamed(b),
          copies[b.id]!,
          (e) => Edge(copies[e.block] ?? e.block, e.arguments),
        ),
    ]);
  }

  /// Blocks from the number [free] on that go to [copy] if all objects have
  /// their usual class.
  List<BasicBlock<MirOp>> _asking(
    Edge into,
    BlockId copy,
    _Slots values,
    int free,
  ) {
    final blocks = <BasicBlock<MirOp>>[];
    ValueId next() => ValueId(values.next++);
    void ask(List<(ValueId, MirOp)> test, {required bool goesOn}) {
      final on = Edge(BlockId(free + 1));
      blocks.add(
        BasicBlock(
          BlockId(free++),
          const [],
          test,
          Branch(test.last.$1, goesOn ? on : into, goesOn ? into : on),
        ),
      );
    }

    _classes.forEach((object, usual) {
      if (_nullable.contains(object)) {
        ask([(next(), IsNull(object))], goesOn: false);
      }
      final tag = next(), number = next();
      ask([
        (tag, ClassTag(object, usual: usual)),
        (number, IntLiteral(usual)),
        (next(), WordEquals(tag, number)),
      ], goesOn: true);
    });
    return blocks..add(
      BasicBlock(
        BlockId(free),
        const [],
        const [],
        Jump(Edge(copy, into.arguments)),
      ),
    );
  }
}

/// As many operations as a copy of a loop is worth, and of what it calls.
const _most = 60, _mostChosen = 24;

int _sizeOf(Iterable<BasicBlock<MirOp>> blocks) =>
    blocks.fold(0, (n, b) => n + b.definitions.length);

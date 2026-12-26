part of '../dartc_optimize.dart';

/// Loops over objects from before them, whose classes no trip changes.
extension DividedLoops on LeafInliner {
  /// Gives small innermost loops of [body] a copy for objects of the usual
  /// class, if all that they call only chooses by that. The copy runs what is
  /// chosen, and one test before the loop finds the way to it.
  MirFunction? _divided(MirFunction body, int maxValues) {
    final tags = _tags;
    if (tags == null || !_seen.add(body.declaration)) return null;
    if (!_hasLoop(body) ||
        !body.blocks.any((b) => b.names && b.definitions.any(_chooses))) {
      return null;
    }
    final loops = body.dominators.loops;
    final calls = <ValueId, MirFunction>{};
    var result = body;
    for (final MapEntry(key: header, value: loop) in loops.entries) {
      if (loop.any((b) => b != header && loops.containsKey(b))) continue;
      result =
          _Division(this, result, header, loop, tags).build(calls) ?? result;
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
    final body = bodyOf(target);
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
  final GeneralTags _tags,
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
    if (!_findClasses()) return null;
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

  /// Whether each way to the loop has asked for more of [value] than only an
  /// object can give.
  bool _isObject(ValueId value) => _body.blocks.any(
    (b) =>
        _body.dominators.dominates(b.id, _header) &&
        b.definitions.any(
          (d) => switch (d.$2) {
            ClassTag(:final receiver) ||
            ReadField(:final receiver) => receiver == value,
            StaticCall(:final target, :final arguments) =>
              arguments.firstOrNull == value && _inliner._usual(target) != null,
            _ => false,
          },
        ),
  );

  /// Whether a test before the loop leads elsewhere if [value] has the class
  /// [tag], such as the one that leaves this loop to others.
  bool _isExcluded(ValueId value, int tag) {
    final words = <ValueId, int>{};
    for (final b in _body.blocks) {
      if (!_body.dominators.dominates(b.id, _header)) continue;
      for (final (id, op) in b.definitions) {
        final word = switch (op) {
          IntLiteral(:final value) => value,
          ClassTag(receiver: final object) ||
          ValueTag(value: final object) when object == value => tag,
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
    // What only the loop takes as an object can be null or a number before it.
    _classes.forEach((value, usual) {
      final tag = next(), number = next(), isUsual = next();
      final on = Edge(BlockId(free + 1));
      blocks.add(
        BasicBlock(BlockId(free++), const [], [
          (tag, _isObject(value) ? ClassTag(value) : ValueTag(value, _tags)),
          (number, IntLiteral(usual)),
          (isUsual, WordEquals(tag, number)),
        ], Branch(isUsual, on, into)),
      );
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

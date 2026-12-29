part of '../dartc_frontend.dart';

/// The statements that one or more cases of a switch share, in its [member].
final class _Body(final Source source, final Node member) {
  late final heads = source.all(source.tree.leftPlace(member));
  late final statements = source.all(source.tree.rightPlace(member));

  /// The patterns in front of the statements.
  Iterable<Node> get cases => heads
      .where((h) => source.kind(h) == .caseHead)
      .map((h) => source.left(h));
  bool get isDefault => heads.any((h) => source.kind(h) == .defaultHead);

  /// The variables that every pattern in front of the statements binds. The
  /// statements after a label can use none.
  /// [Shared cases](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2380-L2381)
  late final Set<Element> bound = labelled || isDefault
      ? const {}
      : cases
            .map((c) {
              final reads = _PatternReads(source);
              reads.visit(source.guarded(c).$1, _matchedValue);
              return reads.variables;
            })
            .reduce((a, b) => a.intersection(b));
  final entries = <_Way>[];
  late final Set<NameId> labels = {
    for (final head in heads)
      if (source.kind(head) == .label) source.tree.leftName(head),
  };
  bool get labelled => labels.isNotEmpty;

  /// The labels that a continue in the statements names.
  Set<NameId> get continued {
    final named = <NameId>{}, tree = source.tree;
    void see(Node node) {
      if (tree.kind(node) == .continuing) named.add(tree.leftName(node));
      eachPart(tree, node, see);
    }

    statements.forEach(see);
    return named;
  }
}

/// Whether the cases of a switch on [type] must cover all of its values.
/// [Exhaustive types](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2503-L2516)
bool _alwaysExhaustive(DartType type) => switch (type.erased) {
  NeverType() => true,
  RecordType(:final positionalFields, :final namedFields) => [
    ...positionalFields,
    ...namedFields,
  ].every((f) => _alwaysExhaustive(f.type)),
  final InterfaceType t when t.isDartAsyncFutureOr => _alwaysExhaustive(
    t.typeArguments.single,
  ),
  final InterfaceType t =>
    t.isDartCoreBool ||
        t.isDartCoreNull ||
        t.element is EnumElement ||
        t.model.declarations.modifiers(t.element.id).has(.sealed),
  TypeParameterType(:final element) => _alwaysExhaustive(element.bound),
  _ => false,
};

extension on _Builder {
  /// Tests [condition], or matches its value, and goes on if that holds. The function given goes on where it does not. Each says whether
  /// control can get there.
  ({bool enters, bool Function() otherwise}) _selects(
    Node condition,
    List<Element> variables,
  ) {
    if (source.kind(condition) != .caseCondition) {
      final test = _condition(condition);
      if (test.answer case final known?) {
        return (enters: known, otherwise: () => !known);
      }
      final yes = _block(), no = _block();
      test.call(yes, no);
      final before = _values(variables);
      _current = yes;
      return (
        enters: true,
        otherwise: () {
          _enter(no, variables, before);
          return true;
        },
      );
    }
    final value = _expression(source.left(condition));
    final pattern = source.right(condition), reads = _PatternReads(source);
    reads.visit(source.guarded(pattern).$1, _matchedValue);
    final m = _Matching(variables, repeated: reads.repeated);
    return (enters: _matches(m, pattern, value), otherwise: () => _retry(m));
  }

  /// [Switch expression](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2650-L2670)
  _Typed _switched(Node node) {
    final value = _expression(source.left(node));
    final cases = source.all(source.tree.rightPlace(node));
    final variables = _modified(node);
    if (_switchedBetween(node, cases, value, variables) case final paths?) {
      return _joinValues(variables, paths);
    }
    final reads = _PatternReads(source);
    for (final c in cases) {
      reads.visit(source.guarded(source.left(c)).$1, _matchedValue);
    }
    final m = _Matching(variables, repeated: reads.repeated);
    final results = <(OpenBlock, _Typed, List<ValueId>)>[];
    for (final (i, c) in cases.indexed) {
      final pattern = source.left(c);
      if (i == cases.length - 1 && source.guarded(pattern).$2.isNone) {
        m.refuted = .never;
      }
      if (_matches(m, pattern, value)) {
        final result = _normal(() => _arm(source.right(c), node));
        if (result != null) {
          results.add((_current, result, _values(variables)));
        }
      }
      if (!_retry(m)) return _joinValues(variables, results);
    }
    _normal(_unreachable);
    return _joinValues(variables, results);
  }

  /// The ends of the [cases] of the switch expression [node] if [_dense] finds the one
  /// that matches.
  List<(OpenBlock, _Typed, List<ValueId>)>? _switchedBetween(
    Node node,
    List<Node> cases,
    _Typed value,
    List<Element> variables,
  ) {
    final ways = [for (final _ in cases) <_Way>[]];
    final missed = _dense(
      [for (final (i, c) in cases.indexed) (source.left(c), ways[i])],
      value,
      variables,
    );
    if (missed == null) return null;
    if (missed) _normal(_unreachable);
    final results = <(OpenBlock, _Typed, List<ValueId>)>[];
    for (final (i, c) in cases.indexed) {
      if (ways[i].isEmpty) continue;
      _joinPaths(variables, [
        for (final (b, values, _) in ways[i]) (b, values),
      ]);
      final result = _normal(() => _arm(source.right(c), node));
      if (result != null) results.add((_current, result, _values(variables)));
    }
    return results;
  }

  /// [Switch statement](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2605-L2648)
  bool _switch(Node node) {
    final value = _expression(source.left(node));
    final variables = _modified(node);
    final bodies = [
      for (final member in source.all(source.tree.rightPlace(node)))
        _Body(source, member),
    ];
    final left = _Breakable(
      node,
      variables,
      _retained?.length ?? 0,
      _breakable,
      loop: bodies.any((b) => b.labelled),
      labels: _labels[node] ?? const {},
      bodies: bodies,
    );
    final missed =
        _dense(
          [
            for (final body in bodies)
              for (final c in body.cases) (c, body.entries),
          ],
          value,
          variables,
        ) ??
        _inOrder(node, bodies, value, variables);
    if (missed) {
      final other = bodies.where((b) => b.isDefault).firstOrNull;
      if (other != null) {
        other.entries.add((_current, _values(variables), const {}));
      } else if (_covers(node, bodies)) {
        _normal(_unreachable);
      } else {
        left.exits.add((_current, _values(variables)));
      }
    }
    _breakable = left;
    _buildBodies(bodies, left);
    _breakable = left.outer;
    if (left.exits.isEmpty) return true;
    _joinPaths(variables, left.exits);
    return false;
  }

  /// Whether one of the cases matches any value. Before patterns a value could
  /// match none.
  bool _covers(Node node, List<_Body> bodies) =>
      source.tree.version.hasPatterns &&
      bodies.every((b) => !b.isDefault) &&
      _alwaysExhaustive(source.type(source.left(node)));

  /// Tries the cases one after the other. Gives whether a value can match
  /// none, and then goes on there.
  bool _inOrder(
    Node node,
    List<_Body> bodies,
    _Typed value,
    List<Element> variables,
  ) {
    final reads = _PatternReads(source);
    for (final body in bodies) {
      for (final c in body.cases) {
        reads.visit(source.guarded(c).$1, _matchedValue);
      }
    }
    final m = _Matching(variables, repeated: reads.repeated);
    final last = _covers(node, bodies) ? bodies.last.cases.last : Node.none;
    for (final body in bodies) {
      for (final c in body.cases) {
        if (c == last && source.guarded(c).$2.isNone) m.refuted = .never;
        if (_matches(m, c, value)) {
          final bound = body.bound.where(_locals.containsKey);
          final values = _values([...variables, ...bound]);
          body.entries.add((_current, values, const {}));
        }
        if (!_retry(m)) return false;
      }
    }
    return true;
  }

  /// Builds the bodies that something reaches. One with a label comes after
  /// those without, since a continue can go there. If a continue goes back to
  /// one, these bodies are a loop that a number steers, so that it has only
  /// one entry.
  void _buildBodies(List<_Body> bodies, _Breakable left) {
    final labelled = bodies.where((b) => b.labelled).toList();
    for (final body in bodies) {
      if (!body.labelled) _buildBody(body, left);
    }
    if (!labelled.indexed.any(
      (b) => b.$2.continued.any((label) {
        final to = labelled.indexWhere((o) => o.labels.contains(label));
        return to >= 0 && to <= b.$1;
      }),
    )) {
      for (final body in labelled) {
        _buildBody(body, left);
      }
      return;
    }
    final entries = [
      for (final (i, body) in labelled.indexed)
        for (final (block, values, _) in body.entries) (block, values, i),
    ];
    if (entries.isEmpty) return;
    final header = _block(_values(left.variables).length + 1);
    left.repeated = (header: header, bodies: labelled);
    for (final (block, values, i) in entries) {
      _current = block;
      _current.end = Jump(Edge(header.id, [...values, _literal(i)]));
    }
    final words = header.parameters.sublist(0, header.parameters.length - 1);
    _enter(header, left.variables, words);
    for (final (i, body) in labelled.indexed) {
      body.entries.clear();
      if (i == labelled.length - 1) {
        body.entries.add((_current, words, const {}));
      } else {
        final here = _block(), next = _block();
        final test = _define(WordEquals(header.parameters.last, _literal(i)));
        _current.end = Branch(test, Edge(here.id), Edge(next.id));
        body.entries.add((here, words, const {}));
        _current = next;
      }
    }
    for (final body in labelled) {
      _buildBody(body, left);
    }
  }

  void _buildBody(_Body body, _Breakable left) {
    if (body.entries.isEmpty) return;
    final bound = body.bound.where(_locals.containsKey);
    _joinPaths(
      [...left.variables, ...bound],
      [for (final (block, values, _) in body.entries) (block, values)],
    );
    if (body.heads.length > 1) _renew(bound.where(closures.boxed.contains));
    final start = _retained?.length ?? 0;
    if (body.statements.any(_statement)) return;
    _lastUses(start);
    _retained?.length = start;
    left.exits.add((_current, _values(left.variables)));
  }

  /// Makes new variables of the shared [bound], which the closures in a guard
  /// do not see.
  /// [Shared case scope](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2391-L2417)
  void _renew(Iterable<Element> bound) {
    for (final v in bound) {
      _locals[v] = _boxed(_loadLocal(v));
    }
  }

  /// Finds the case of an integer, a text or an enum value by halving the
  /// constants, or gives null if one of the [cases] has another pattern. The
  /// number of a text is its place among those of the cases. Each case has the
  /// list for the ways to it. Gives whether a value can match none, and then
  /// goes on there.
  bool? _dense(
    List<(Node, List<_Way>)> cases,
    _Typed value,
    List<Element> variables,
  ) {
    final keys = <int, List<_Way>>{}, texts = <String>[];
    List<_Way>? others;
    search:
    for (final (c, ways) in cases) {
      final (pattern, guard) = source.guarded(c);
      if (!guard.isNone) return null;
      for (final p in _alternatives(pattern)) {
        if (_matchesAny(p)) {
          others = ways;
          break search;
        }
        final key = _ordinal(p, value.kind, texts);
        if (key == null) return null;
        keys.putIfAbsent(key, () => ways);
      }
    }
    if (keys.length < 3) return null;
    final (word, domain) = switch (value.kind) {
      final _Instances kind => (
        _define(ReadField(value.word, 0)),
        (0, (kind.classes.single.element as EnumElement).constants.length),
      ),
      _Value.string => (_placeAmong(texts, value), (-1, texts.length)),
      _ => (value.word, null),
    };
    final missed = _halve(
      word,
      keys.keys.toList()..sort(),
      keys,
      variables,
      domain,
    );
    if (!missed || others == null) return missed;
    others.add((_current, _values(variables), const {}));
    return false;
  }

  bool _matchesAny(Node pattern) =>
      switch (source.kind(pattern)) {
        .variablePattern || .namePattern => true,
        _ => false,
      } &&
      source.isWildcard(pattern) &&
      source.writtenType(pattern).isNone;

  /// The place of [value] among [texts], or -1.
  ValueId _placeAmong(List<String> texts, _Typed value) {
    final slots = _slotsOf(model.stringType);
    final table = sources._constantSlots(slots, [
      for (final text in texts) _address(sources._string(text).symbol),
    ]);
    return _callOwn('_placeAmong', const [], [
      .of(slots, _define(ConstantReference(table.reference!))),
      .of(_Value.integer, _literal(texts.length)),
      value,
    ]).word;
  }

  List<Node> _alternatives(Node pattern) => source.kind(pattern) == .orPattern
      ? [
          ..._alternatives(source.left(pattern)),
          ..._alternatives(source.right(pattern)),
        ]
      : [pattern];

  /// The number that stands for a constant of the family [kind]. A new text
  /// comes to [texts].
  int? _ordinal(Node pattern, _Kind kind, List<String> texts) {
    final Constant? constant;
    switch (source.kind(pattern)) {
      case .constantPattern:
        constant = source.constantOr(source.left(pattern));
      case .namePattern when source.isConstantName(pattern):
        constant = source.constantOr(pattern);
      default:
        return null;
    }
    if (kind == _Value.integer) return constant?.integer;
    if (kind == _Value.string) {
      final text = constant?.text;
      if (text == null) return null;
      final at = texts.indexOf(text);
      if (at >= 0) return at;
      texts.add(text);
      return texts.length - 1;
    }
    if (kind case _Instances(
      classes: [_Class(:final EnumElement element)],
      types: [],
      nullable: false,
    )) {
      return constant?.type == element.thisType ? constant?.enumIndex : null;
    }
    return null;
  }

  /// Sends [word] the way of its key. A [domain] says which numbers the
  /// word can be, so that a full set of keys needs no last comparison.
  bool _halve(
    ValueId word,
    List<int> sorted,
    Map<int, List<_Way>> keys,
    List<Element> variables,
    (int, int)? domain,
  ) {
    final values = _values(variables);
    final missed = <OpenBlock>[];
    void select(int from, int to, int? low, int? high) {
      final ways = keys[sorted[from]]!;
      final covers =
          low == sorted[from] &&
          high == sorted[to - 1] + 1 &&
          to - from == high! - low! &&
          sorted.getRange(from, to).every((k) => identical(keys[k], ways));
      if (covers) {
        ways.add((_current, values, const {}));
        return;
      }
      if (to - from == 1) {
        final hit = _block(), miss = _block();
        final test = _define(WordEquals(word, _literal(sorted[from])));
        _current.end = Branch(test, Edge(hit.id), Edge(miss.id));
        ways.add((hit, values, const {}));
        missed.add(miss);
        return;
      }
      final middle = (from + to) ~/ 2, bound = sorted[middle];
      final below = _block(), above = _block();
      final test = _define(IntLess(word, _literal(bound)));
      _current.end = Branch(test, Edge(below.id), Edge(above.id));
      _current = below;
      select(from, middle, low, bound);
      _current = above;
      select(middle, to, bound, high);
    }

    select(0, sorted.length, domain?.$1, domain?.$2);
    if (missed.isEmpty) return false;
    _joinPaths(variables, [for (final block in missed) (block, values)]);
    return true;
  }
}

part of '../dartc_frontend.dart';

/// The statements that one or more cases of a switch share.
final class _Body(final List<SwitchMember> members) {
  /// The variables that every pattern in front of the statements binds. The
  /// statements after a label can use none.
  /// [Shared cases](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2380-L2381)
  late final Set<Element> bound = labelled
      ? const {}
      : members
            .map((m) {
              final reads = _PatternReads();
              if (m is SwitchPatternCase) {
                reads.visit(m.guardedPattern.pattern, _matchedValue);
              }
              return reads.variables;
            })
            .reduce((a, b) => a.intersection(b));
  final entries = <_Way>[];
  bool get labelled => members.any((m) => m.labels.isNotEmpty);

  /// The cases that a continue in the statements names.
  Set<SwitchMember> get continued {
    final jumps = _CaseJumps();
    for (final statement in members.last.statements) {
      statement.accept(jumps);
    }
    return jumps.targets;
  }
}

final class _CaseJumps() extends RecursiveAstVisitor<void> {
  final targets = <SwitchMember>{};

  @override
  void visitContinueStatement(ContinueStatement node) {
    if (node.target case final SwitchMember target) targets.add(target);
  }
}

/// Whether the cases of a switch on [type] must cover all of its values.
/// [Exhaustive types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2503-L2516)
bool _alwaysExhaustive(DartType type) => switch (type.extensionTypeErasure) {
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
        switch (t.element) {
          ClassElement(:final isSealed) => isSealed,
          _ => false,
        },
  TypeParameterType(:final bound) => _alwaysExhaustive(bound),
  _ => false,
};

extension on _Builder {
  /// Tests [expression], or matches it against [clause], and goes on if that
  /// holds. The function given goes on where it does not. Each says whether
  /// control can get there.
  ({bool enters, bool Function() otherwise}) _selects(
    Expression expression,
    CaseClause? clause,
    List<Element> variables,
  ) {
    if (clause == null) {
      final test = _condition(expression);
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
    final value = _expression(expression), pattern = clause.guardedPattern;
    final reads = _PatternReads()..visit(pattern.pattern, _matchedValue);
    final m = _Matching(variables, repeated: reads.repeated);
    return (enters: _matches(m, pattern, value), otherwise: () => _retry(m));
  }

  /// [Switch expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2650-L2670)
  _Typed _switched(SwitchExpression node) {
    final value = _expression(node.expression);
    final reads = _PatternReads();
    for (final c in node.cases) {
      reads.visit(c.guardedPattern.pattern, _matchedValue);
    }
    final variables = _modified(node);
    final m = _Matching(variables, repeated: reads.repeated);
    final results = <(_Block, _Typed, List<ValueId>)>[];
    for (final (i, c) in node.cases.indexed) {
      final pattern = c.guardedPattern;
      if (i == node.cases.length - 1 && pattern.whenClause == null) {
        m.refuted = .never;
      }
      if (_matches(m, pattern, value)) {
        final result = _normal(() => _expression(c.expression));
        if (result != null) {
          results.add((_current, result, _values(variables)));
        }
      }
      if (!_retry(m)) return _joinValues(variables, results);
    }
    _normal(_unreachable);
    return _joinValues(variables, results);
  }

  /// [Switch statement](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2605-L2648)
  bool _switch(SwitchStatement node) {
    final value = _expression(node.expression);
    final variables = _modified(node);
    final bodies = <_Body>[], shared = <SwitchMember>[];
    for (final (i, member) in node.members.indexed) {
      shared.add(member);
      if (member.statements.isEmpty && i < node.members.length - 1) continue;
      bodies.add(_Body([...shared]));
      shared.clear();
    }
    final left = _Breakable(
      node,
      variables,
      _retained?.length ?? 0,
      _breakable,
      loop: bodies.any((b) => b.labelled),
      bodies: bodies,
    );
    final missed =
        _dense(node, bodies, value, variables) ??
        _inOrder(node, bodies, value, variables);
    if (missed) {
      final other = bodies
          .where((b) => b.members.any((m) => m is SwitchDefault))
          .firstOrNull;
      if (other != null) {
        other.entries.add((_current, _values(variables), const {}));
      } else if (_covers(node)) {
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
  bool _covers(SwitchStatement node) =>
      node.members.every((m) => m is SwitchPatternCase) &&
      _alwaysExhaustive(node.expression.staticType!);

  /// Tries the cases one after the other. Gives whether a value can match
  /// none, and then goes on there.
  bool _inOrder(
    SwitchStatement node,
    List<_Body> bodies,
    _Typed value,
    List<Element> variables,
  ) {
    final reads = _PatternReads();
    for (final member in node.members) {
      if (member is SwitchPatternCase) {
        reads.visit(member.guardedPattern.pattern, _matchedValue);
      }
    }
    final m = _Matching(variables, repeated: reads.repeated);
    final covers = _covers(node);
    for (final body in bodies) {
      for (final member in body.members) {
        final bool enters;
        switch (member) {
          case SwitchDefault():
            continue;
          case SwitchCase(:final expression):
            enters = _holds(
              () => _matchConstant(m, expression, value, _matchedValue),
            );
          case SwitchPatternCase(:final guardedPattern):
            if (covers &&
                member == node.members.last &&
                guardedPattern.whenClause == null) {
              m.refuted = .never;
            }
            enters = _matches(m, guardedPattern, value);
        }
        if (enters) {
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
      (b) => b.$2.continued.any(
        (m) =>
            labelled.indexWhere((other) => other.members.contains(m)) <= b.$1,
      ),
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
    if (body.members.length > 1) _renew(bound.where(closures.boxed.contains));
    final start = _retained?.length ?? 0;
    if (body.members.last.statements.any(_statement)) return;
    _lastUses(start);
    _retained?.length = start;
    left.exits.add((_current, _values(left.variables)));
  }

  /// Makes new variables of the shared [bound], which the closures in a guard
  /// do not see.
  /// [Shared case scope](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2391-L2417)
  void _renew(Iterable<Element> bound) {
    for (final v in bound) {
      _locals[v] = _boxed(_loadLocal(v));
    }
  }

  /// Finds the case of an integer, a boolean or an enum value by halving the
  /// constants, or gives null if a case has another pattern.
  bool? _dense(
    SwitchStatement node,
    List<_Body> bodies,
    _Typed value,
    List<Element> variables,
  ) {
    final keys = <int, _Body>{};
    for (final body in bodies) {
      for (final member in body.members) {
        if (member is SwitchDefault) continue;
        if (member is! SwitchPatternCase ||
            member.guardedPattern.whenClause != null) {
          return null;
        }
        for (final p in _alternatives(member.guardedPattern.pattern)) {
          final key = _ordinal(p, value.kind);
          if (key == null) return null;
          keys.putIfAbsent(key, () => body);
        }
      }
    }
    if (keys.length < 3) return null;
    final kind = value.kind;
    final word = kind is _Instances
        ? _define(ReadField(value.word, 0))
        : value.word;
    return _halve(
      word,
      keys.keys.toList()..sort(),
      keys,
      variables,
      kind is _Instances
          ? (0, (kind.classes.single.element as EnumElement).constants.length)
          : null,
    );
  }

  Iterable<DartPattern> _alternatives(DartPattern pattern) =>
      switch (pattern.unParenthesized) {
        LogicalOrPattern(:final leftOperand, :final rightOperand) => [
          ..._alternatives(leftOperand),
          ..._alternatives(rightOperand),
        ],
        final other => [other],
      };

  /// The number that stands for a constant of the family [kind].
  int? _ordinal(DartPattern pattern, _Kind kind) {
    if (pattern is! ConstantPattern) return null;
    final constant = pattern.expression.computeConstantValue()?.value;
    if (kind == _Value.integer) return constant?.toIntValue();
    if (kind case _Instances(
      classes: [_Class(:final EnumElement element)],
      nullable: false,
    )) {
      final field = constant?.variable;
      final index = element.constants.indexWhere((c) => c == field);
      return index < 0 ? null : index;
    }
    return null;
  }

  /// Sends [word] to the body of its key. A [domain] says which numbers the
  /// word can be, so that a full set of keys needs no last comparison.
  bool _halve(
    ValueId word,
    List<int> sorted,
    Map<int, _Body> keys,
    List<Element> variables,
    (int, int)? domain,
  ) {
    final values = _values(variables);
    final missed = <_Block>[];
    void select(int from, int to, int? low, int? high) {
      final body = keys[sorted[from]]!;
      final covers =
          low == sorted[from] &&
          high == sorted[to - 1] + 1 &&
          to - from == high! - low! &&
          sorted.getRange(from, to).every((k) => keys[k] == body);
      if (covers) {
        body.entries.add((_current, values, const {}));
        return;
      }
      if (to - from == 1) {
        final hit = _block(), miss = _block();
        final test = _define(WordEquals(word, _literal(sorted[from])));
        _current.end = Branch(test, Edge(hit.id), Edge(miss.id));
        body.entries.add((hit, values, const {}));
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

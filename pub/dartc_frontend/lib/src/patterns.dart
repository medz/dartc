part of '../dartc_frontend.dart';

/// Names one read of a matched value, or of what an earlier read gave.
/// [Invocation keys](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L3289-L3318)
final class const _ReadKey(
  final Object? parent,
  final String member, {
  final Element? extension,
  final Object? argument,
}) {
  @override
  bool operator ==(Object other) =>
      other is _ReadKey &&
      member == other.member &&
      extension == other.extension &&
      argument == other.argument &&
      parent == other.parent;

  @override
  int get hashCode => Object.hash(parent, member, extension, argument);
}

/// What a read gave. If `done` is not null, it says whether the read has
/// happened on the way here.
typedef _Read = ({_Typed value, ValueId? done});

/// One way into a block, with the values it brings and the reads it made.
typedef _Way = (OpenBlock, List<ValueId>, Map<_ReadKey, _Read>);

/// What follows a test that a value does not pass.
enum _Refuted() {
  /// The next case is tried.
  leaves,

  /// A declaration or assignment throws.
  throws,

  /// The other cases take every value that fails, so none arrives here.
  never,
}

/// The patterns that are tried on one value, in order.
final class _Matching(
  /// The variables that a guard can write.
  final List<Element> variables, {
  var _Refuted refuted = .leaves,

  /// The reads that more than one pattern can make.
  final Set<_ReadKey> repeated = const {},

  /// Whether the names of the pattern are variables that it sets.
  final bool assigns = false,
}) {
  var misses = <_Way>[];
  var reads = <_ReadKey, _Read>{};

  /// What an assignment stores once the whole pattern has matched.
  final assigned = <(VariableElement, _Typed)>[];
}

const _matchedValue = _ReadKey(null, 'this');

/// Finds the reads and the variables of patterns before any is built.
final class _PatternReads(final Source source) {
  final _counts = <_ReadKey, int>{};
  final variables = <Element>{};

  Set<_ReadKey> get repeated => {
    for (final MapEntry(:key, :value) in _counts.entries)
      if (value > 1) key,
  };

  _ReadKey _add(_ReadKey key) {
    _counts.update(key, (n) => n + 1, ifAbsent: () => 1);
    return key;
  }

  void visit(Node pattern, Object parent) {
    final tree = source.tree;
    final left = source.left(pattern), right = source.right(pattern);
    switch (source.kind(pattern)) {
      case .castPattern || .nullCheckPattern || .nullAssertPattern:
        visit(left, parent);
      case .orPattern || .andPattern:
        visit(left, parent);
        visit(right, parent);
      case .variablePattern:
        if (source.localAt(pattern) case final variable?
            when !source.isWildcard(pattern)) {
          variables.add(variable);
        }
      case .constantPattern:
        _add(source.constantKey(parent, left));
      case .namePattern when source.isConstantName(pattern):
        _add(source.constantKey(parent, pattern));
      case .objectPattern:
        for (final f in source.all(tree.rightPlace(pattern))) {
          visit(source.right(f), _add(source.fieldKey(parent, f)));
        }
      case .recordPattern:
        for (final (i, f) in source.all(tree.leftPlace(pattern)).indexed) {
          visit(source.fieldPattern(f), source.fieldKey(parent, f, i));
        }
      case .listPattern:
        _add(_ReadKey(parent, 'length'));
        final elements = source.all(tree.rightPlace(pattern));
        for (final (key, item) in source.elementKeys(parent, elements)) {
          if (!item.isNone) visit(item, _add(key));
        }
      case .mapPattern:
        for (final e in source.all(tree.rightPlace(pattern))) {
          _add(source.entryKey(parent, e, 'present'));
          visit(source.right(e), _add(source.entryKey(parent, e, 'map[]')));
        }
      case final kind when _relations.containsKey(kind):
        _add(source.relationalKey(parent, pattern));
      default:
        break;
    }
  }
}

const _relations = {
  Kind.equalPattern: '==',
  Kind.notEqualPattern: '!=',
  Kind.lessPattern: '<',
  Kind.greaterPattern: '>',
  Kind.lessEqualPattern: '<=',
  Kind.greaterEqualPattern: '>=',
};

extension on Source {
  /// Whether [pattern] names a constant and no variable.
  bool isConstantName(Node pattern) {
    if (isWildcard(pattern)) return false;
    final local = localAt(pattern);
    return local == null || local is LocalVariableElement && local.isConst;
  }

  /// The pattern of the [field] of a record.
  Node fieldPattern(Node field) =>
      kind(field) == .fieldPattern ? right(field) : field;

  /// Without a name the field of a record is the one at [index].
  _ReadKey fieldKey(Object parent, Node field, [int? index]) => _ReadKey(
    parent,
    kind(field) == .fieldPattern ? fieldName(field) : '$index',
    extension: switch (meant(field)?.enclosingElement) {
      final ExtensionElement e when kind(field) == .fieldPattern => e,
      _ => null,
    },
  );

  _ReadKey constantKey(Object parent, Node constant) =>
      _ReadKey(parent, 'constant==', argument: constantOr(constant));

  _ReadKey relationalKey(Object parent, Node pattern) => _ReadKey(
    parent,
    _relations[kind(pattern)]!,
    argument: constantOr(left(pattern)),
  );
}

/// [Matching](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2842-L3152)
extension on _Builder {
  /// Goes on in the current block only if [value] matches [pattern].
  void _matchPattern(
    _Matching m,
    Node pattern,
    _Typed value, [
    _ReadKey key = _matchedValue,
  ]) => _building(pattern, () => _matchBody(m, pattern, value, key));

  void _matchBody(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final left = source.left(pattern), right = source.right(pattern);
    final type = source.coerced(pattern);
    switch (source.kind(pattern)) {
      case .variablePattern || .namePattern when source.isWildcard(pattern):
        if (!source.writtenType(pattern).isNone) {
          _narrowed(m, pattern, value, type);
        }
      case .variablePattern:
        _bindPattern(pattern, _narrowed(m, pattern, value, type));
      case .namePattern when m.refuted != .throws:
        _matchConstant(m, pattern, value, key);
      case .namePattern when m.assigns:
        final v = source.variableAt(pattern);
        m.assigned.add((v, _narrowed(m, pattern, value, v.type)));
      case .namePattern:
        _bindPattern(pattern, _narrowed(m, pattern, value, type));
      case .castPattern:
        final cast = _checked(source.type(right), value);
        _matchPattern(m, left, _refined(cast, source.type(right)), key);
      case .nullCheckPattern:
        if (_isNull(value) case final absent?) {
          _pass(m, _define(_isZero(absent)));
        }
        _matchPattern(m, left, _present(value, source.type(left)), key);
      case .nullAssertPattern:
        _matchPattern(m, left, _presentOrThrow(value, source.type(left)), key);
      case .constantPattern:
        _matchConstant(m, left, value, key);
      case .andPattern:
        _matchPattern(m, left, value, key);
        _matchPattern(m, right, _refined(value, source.type(right)), key);
      case .orPattern:
        _matchEither(m, pattern, value, key);
      case .recordPattern:
        _matchRecord(m, pattern, value, key);
      case .objectPattern:
        _matchObject(m, pattern, value, key);
      case .listPattern:
        _matchList(m, pattern, value, key);
      case .mapPattern:
        _matchMap(m, pattern, value, key);
      case final kind when _relations.containsKey(kind):
        _matchRelation(m, pattern, value, key);
      default:
        throw const _OutsideSlice();
    }
  }

  /// Leaves the match unless [test] holds.
  void _pass(_Matching m, ValueId test) {
    final known = _constantOf(test);
    if (known != null && known != 0) return;
    switch (m.refuted) {
      case .leaves when known == 0:
        m.misses.add((_current, _values(m.variables), Map.of(m.reads)));
        throw const _Abrupt();
      case .leaves:
        final hit = _block(), miss = _block();
        _current.end = Branch(test, Edge(hit.id), Edge(miss.id));
        m.misses.add((miss, _values(m.variables), Map.of(m.reads)));
        _current = hit;
      case .throws when known == 0:
        _fail(.noMatch);
      case .throws:
        _require(test, .noMatch);
      case .never:
        if (known == 0) _unreachable();
    }
  }

  /// [value] as an instance of [type]. The static type of the matched value
  /// can make the test needless.
  _Typed _narrowed(_Matching m, Node pattern, _Typed value, DartType type) {
    final from = source.type(pattern);
    if (m.refuted == .throws) {
      return _refined(_checked(type, value, own: from), type);
    }
    if (model.isSubtypeOf(from, type)) {
      return _refined(value, from);
    }
    _pass(m, _hasType(value, type));
    return _refined(value, type);
  }

  /// A variable that several alternatives bind has its declared kind in each.
  void _bindPattern(Node pattern, _Typed value) {
    final v = source.variableAt(pattern);
    _initialize(
      v,
      v is LocalVariableElement && v.isShared
          ? _as(value, _declared(v.type) ?? (throw const _OutsideSlice()))
          : value,
    );
  }

  /// The result of [read], which happens at most once for one matched value.
  _Typed _once(_Matching m, _ReadKey key, _Typed Function() read) {
    if (!m.repeated.contains(key)) return read();
    final known = m.reads[key];
    final value = switch (known) {
      null => read(),
      (:final value, done: null) => value,
      (:final value, :final done?) => _choose(done, () => value, read),
    };
    m.reads[key] = (value: value, done: null);
    return value;
  }

  void _matchConstant(_Matching m, Node constant, _Typed value, _ReadKey key) {
    _Typed equal() => _boolean(_equality(_constantIn(constant), value));
    final isName = source.kind(constant) == .namePattern;
    final own = _declared(
      isName ? source.coerced(constant) : source.type(constant),
    );
    final result =
        [
          value.kind,
          own,
        ].any((kind) => kind is _Instances || kind == _Value.managed)
        ? _once(m, source.constantKey(key, constant), equal)
        : equal();
    _pass(m, result.word);
  }

  /// The value of a constant in a pattern, which can be a name alone.
  _Typed _constantIn(Node node) {
    if (source.kind(node) != .namePattern) return _expression(node);
    final type = source.coerced(node);
    return switch (source.meant(node)) {
      final VariableElement v => _refined(_readVariable(v), type),
      final GetterElement get => _refined(_global(get), type),
      _ => _constant(source.constant(node)),
    };
  }

  void _matchRelation(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final op = _relations[source.kind(pattern)]!;
    _Typed compare() {
      final operand = _expression(source.left(pattern));
      if (op == '==') return _boolean(_equality(value, operand));
      if (op == '!=') {
        return _boolean(_define(_isZero(_equality(value, operand))));
      }
      final result = _operate(
        source.meant(pattern) as MethodElement?,
        op,
        _refined(value, source.type(pattern)),
        operand,
        type: source.type(pattern),
      );
      return _checked(model.boolType, result);
    }

    final result = _once(m, source.relationalKey(key, pattern), compare);
    _pass(m, _as(result, _Value.boolean).word);
  }

  /// The right alternative is tried only if the left one fails. Both bind the
  /// same variables.
  void _matchEither(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final misses = m.misses, refuted = m.refuted;
    m.misses = [];
    m.refuted = .leaves;
    final bound = (_PatternReads(source)..visit(pattern, key)).variables;
    final ways = <_Way>[];
    late List<Element> variables;
    void alternative(Node p) => _normal(() {
      _matchPattern(m, p, value, key);
      variables = [...m.variables, ...bound.where(_locals.containsKey)];
      ways.add((_current, _values(variables), m.reads));
    });
    alternative(source.left(pattern));
    final missed = _retry(m);
    m.misses = misses;
    m.refuted = refuted;
    if (missed) alternative(source.right(pattern));
    if (ways.isEmpty) throw const _Abrupt();
    _meet(m, variables, ways);
  }

  void _matchRecord(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final record = _shaped(m, value, _requiredType(pattern));
    var position = 0;
    final fields = source.all(source.tree.leftPlace(pattern));
    for (final (i, f) in fields.indexed) {
      final name = source.kind(f) == .fieldPattern
          ? source.fieldName(f)
          : '\$${++position}';
      final field = _recordProperty(record, name)!;
      _matchPattern(
        m,
        source.fieldPattern(f),
        field,
        source.fieldKey(key, f, i),
      );
    }
  }

  /// The type that a value has if [pattern] matches it. Of the fields it has
  /// only the types that are tested before the match runs any code of the
  /// program. So one test can find them all.
  RecordType _requiredType(Node pattern) {
    final positional = <DartType>[], named = <(String, DartType)>[];
    var isFirst = true;
    for (final f in source.all(source.tree.leftPlace(pattern))) {
      final own = isFirst ? _testedType(source.fieldPattern(f)) : null;
      isFirst = own != null;
      final type = own ?? model.objectQuestionType;
      if (source.kind(f) == .fieldPattern) {
        named.add((source.fieldName(f), type));
      } else {
        positional.add(type);
      }
    }
    named.sort((a, b) => a.$1.compareTo(b.$1));
    return model.recordType(positional, {
      for (final (name, t) in named) name: t,
    });
  }

  /// The type of all that [pattern] matches, or null if it asks more.
  DartType? _testedType(Node pattern) => switch (source.kind(pattern)) {
    .variablePattern || .namePattern when source.isWildcard(pattern) =>
      source.writtenType(pattern).isNone
          ? model.objectQuestionType
          : scope.resolve(source.coerced(pattern)),
    .variablePattern => scope.resolve(source.coerced(pattern)),
    _ => null,
  };

  /// [value] as a record of [type]. Where the kind of [value] tells its fields,
  /// they keep that.
  _Typed _shaped(_Matching m, _Typed value, RecordType type) {
    final kind = value.kind, own = _declared(type);
    if (own is! _Record) throw const _OutsideSlice();
    if (kind is _Record && kind.shape == own.shape) {
      if (kind.nullable) _pass(m, _define(_isZero(_isNull(value)!)));
      return _as(value, kind.present);
    }
    if (kind != _Value.managed) {
      _pass(m, _literal(0));
      _unreachable();
    }
    _pass(m, _isBoxed(value.word, type));
    return _unbox(value.word, own);
  }

  void _matchObject(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final type = source.coerced(pattern);
    final object = _narrowed(m, pattern, value, type);
    for (final f in source.all(source.tree.rightPlace(pattern))) {
      final read = source.fieldKey(key, f), part = source.right(f);
      final field = _once(m, read, () {
        final given = _property(
          object,
          null,
          source.fieldName(f),
          source.meant(f),
          type: type,
        );
        return _refined(given, source.type(part));
      });
      _matchPattern(m, part, field, read);
    }
  }

  /// Goes on where the match failed, or gives false if it cannot fail.
  bool _retry(_Matching m) {
    final ways = m.misses;
    m.misses = [];
    if (ways.isEmpty) return false;
    _meet(m, m.variables, ways);
    return true;
  }

  /// Joins [ways], each with the values of [variables]. A read made on only
  /// some of them brings a word that says so.
  void _meet(_Matching m, List<Element> variables, List<_Way> ways) {
    final first = ways.first.$3;
    m.reads = {};
    final joined = <(_ReadKey, _Kind, bool)>[];
    for (final key in {for (final (_, _, reads) in ways) ...reads.keys}) {
      final all = [for (final (_, _, reads) in ways) reads[key]];
      final read = all.nonNulls.first;
      if (all.every(
        (r) =>
            r != null &&
            r.done == read.done &&
            r.value.kind == read.value.kind &&
            r.value.lanes.indexed.every((l) => l.$2 == read.value.lanes[l.$1]),
      )) {
        m.reads[key] = first[key]!;
        continue;
      }
      final kind = all.nonNulls
          .map((r) => r.value.kind)
          .reduce((a, b) => _joinKinds(a, b) ?? (throw const _OutsideSlice()));
      joined.add((key, kind, all.any((r) => r == null || r.done != null)));
    }
    final values = _joinPaths(variables, [
      for (final (block, values, reads) in ways)
        _bringing(block, values, reads, joined),
    ]);
    var from = values.length;
    for (final (_, kind, partial) in joined) {
      from -= kind.lanes.length + (partial ? 1 : 0);
    }
    for (final (key, kind, partial) in joined) {
      final end = from + kind.lanes.length;
      m.reads[key] = (
        value: _Typed(kind, values.sublist(from, end)),
        done: partial ? values[end] : null,
      );
      from = partial ? end + 1 : end;
    }
  }

  (OpenBlock, List<ValueId>) _bringing(
    OpenBlock block,
    List<ValueId> values,
    Map<_ReadKey, _Read> reads,
    List<(_ReadKey, _Kind, bool)> joined,
  ) {
    _current = block;
    final words = [
      ...values,
      for (final (key, kind, partial) in joined)
        if (reads[key] case (:final value, :final done)) ...[
          ..._as(value, kind).lanes,
          if (partial) done ?? _literal(1),
        ] else ...[
          ..._zero(kind).lanes,
          _literal(0),
        ],
    ];
    return (_current, words);
  }

  /// A declaration binds its variables, and an assignment stores them once
  /// the whole pattern matched.
  /// [Pattern assignment](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2587-L2603)
  _Typed _destructure(Node pattern, Node expression, {bool assigns = false}) {
    final value = _expression(expression);
    _destructured(pattern, value, assigns: assigns);
    return value;
  }

  void _destructured(Node pattern, _Typed value, {bool assigns = false}) {
    final m = _Matching(
      const [],
      refuted: .throws,
      repeated: (_PatternReads(source)..visit(pattern, _matchedValue)).repeated,
      assigns: assigns,
    );
    _matchPattern(m, pattern, value);
    for (final (v, value) in m.assigned) {
      _variablePlace(v).write(value);
    }
  }

  /// Matches [value] and then tests the guard. Gives false if no value does
  /// both.
  bool _matches(_Matching m, Node guarded, _Typed value) => _holds(() {
    final (pattern, guard) = source.guarded(guarded);
    _matchPattern(m, pattern, value);
    if (guard.isNone) return;
    final test = _condition(guard);
    final yes = _block(), no = _block();
    test.call(yes, no);
    m.misses.add((no, _values(m.variables), Map.of(m.reads)));
    _current = yes;
  });

  /// Whether control gets to the end of [test].
  bool _holds(void Function() test) =>
      _normal(() {
        test();
        return true;
      }) ??
      false;
}

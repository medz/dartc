part of '../dartc_frontend.dart';

/// Names one read of a matched value, or of what an earlier read gave.
/// [Invocation keys](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L3289-L3318)
typedef _ReadKey = ({
  Object? parent,
  String member,
  Element? extension,
  Object? argument,
});

/// What a read gave. If `done` is not null, it says whether the read has
/// happened on the way here.
typedef _Read = ({_Typed value, ValueId? done});

/// One way into a block, with the values it brings and the reads it made.
typedef _Way = (_Block, List<ValueId>, Map<_ReadKey, _Read>);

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
}) {
  var misses = <_Way>[];
  var reads = <_ReadKey, _Read>{};

  /// What an assignment stores once the whole pattern has matched.
  final assigned = <(VariableElement, _Typed)>[];
}

const _ReadKey _matchedValue = (
  parent: null,
  member: 'this',
  extension: null,
  argument: null,
);

_ReadKey _readKey(
  Object parent,
  String member, {
  Element? extension,
  Object? argument,
}) =>
    (parent: parent, member: member, extension: extension, argument: argument);

/// The variable that stands for [v] wherever cases or alternatives share it.
Element _shared(Element v) {
  while (v is PatternVariableElement) {
    final join = v.join;
    if (join == null) return v;
    v = join;
  }
  return v;
}

/// Finds the reads and the variables of patterns before any is built.
final class _PatternReads() {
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

  void visit(DartPattern pattern, Object parent) {
    switch (pattern) {
      case ParenthesizedPattern(:final pattern) ||
          CastPattern(:final pattern) ||
          NullCheckPattern(:final pattern) ||
          NullAssertPattern(:final pattern):
        visit(pattern, parent);
      case LogicalOrPattern(:final leftOperand, :final rightOperand) ||
          LogicalAndPattern(:final leftOperand, :final rightOperand):
        visit(leftOperand, parent);
        visit(rightOperand, parent);
      case DeclaredVariablePattern(:final declaredFragment?):
        variables.add(_shared(declaredFragment.element));
      case ConstantPattern(:final expression):
        _add(_constantKey(parent, expression));
      case RelationalPattern():
        _add(_relationalKey(parent, pattern));
      case ObjectPattern(:final fields):
        for (final f in fields) {
          visit(f.pattern, _add(_fieldKey(parent, f)));
        }
      case RecordPattern(:final fields):
        for (final f in fields) {
          visit(f.pattern, _fieldKey(parent, f));
        }
      case ListPattern(:final elements):
        _add(_readKey(parent, 'length'));
        for (final (key, item) in _elementKeys(parent, elements)) {
          if (item != null) visit(item, _add(key));
        }
      default:
        break;
    }
  }
}

_ReadKey _fieldKey(Object parent, PatternField field) => _readKey(
  parent,
  field.effectiveName ??
      '${(field.parent as RecordPattern).fields.indexOf(field)}',
  extension: switch (field.element?.enclosingElement) {
    final ExtensionElement e => e,
    _ => null,
  },
);

_ReadKey _constantKey(Object parent, Expression constant) => _readKey(
  parent,
  'constant==',
  argument: constant.computeConstantValue()?.value,
);

_ReadKey _relationalKey(Object parent, RelationalPattern pattern) => _readKey(
  parent,
  pattern.operator.lexeme,
  argument: pattern.operand.computeConstantValue()?.value,
);

/// The key and the pattern of each element. A rest element without a pattern
/// reads nothing.
Iterable<(_ReadKey, DartPattern?)> _elementKeys(
  Object parent,
  List<ListPatternElement> elements,
) sync* {
  final rest = elements.indexWhere((e) => e is RestPatternElement);
  for (final (i, e) in elements.indexed) {
    final after = elements.length - 1 - i;
    yield switch (e) {
      RestPatternElement(:final pattern) => (
        _readKey(parent, 'sublist()', argument: (i, after)),
        pattern,
      ),
      final item => (
        rest < 0 || i < rest
            ? _readKey(parent, '[]', argument: i)
            : _readKey(parent, 'tail[]', argument: after),
        item as DartPattern,
      ),
    };
  }
}

/// [Matching](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2842-L3152)
extension on _Builder {
  /// Goes on in the current block only if [value] matches [pattern].
  void _match(
    _Matching m,
    DartPattern pattern,
    _Typed value, [
    _ReadKey key = _matchedValue,
  ]) {
    final outer = at;
    at = pattern;
    _matchBody(m, pattern, value, key);
    at = outer;
  }

  void _matchBody(
    _Matching m,
    DartPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    switch (pattern) {
      case ParenthesizedPattern(:final pattern):
        _match(m, pattern, value, key);
      case WildcardPattern(:final type):
        if (type != null) _narrowed(m, pattern, value, type.type!);
      case DeclaredVariablePattern(:final declaredFragment?):
        final v = declaredFragment.element;
        _bindPattern(v, _narrowed(m, pattern, value, v.type));
      case AssignedVariablePattern(element: final VariableElement v):
        m.assigned.add((v, _narrowed(m, pattern, value, v.type)));
      case CastPattern(:final pattern, :final type):
        final cast = _checked(type.type!, value);
        _match(m, pattern, _refined(cast, type.type!), key);
      case NullCheckPattern(:final pattern):
        if (_isNull(value) case final absent?) {
          _pass(m, _define(_isZero(absent)));
        }
        _match(m, pattern, _present(value, pattern.matchedValueType!), key);
      case NullAssertPattern(:final pattern):
        _match(
          m,
          pattern,
          _presentOrThrow(value, pattern.matchedValueType!),
          key,
        );
      case ConstantPattern(:final expression):
        _matchConstant(m, expression, value, key);
      case RelationalPattern():
        _matchRelation(m, pattern, value, key);
      case LogicalAndPattern(:final leftOperand, :final rightOperand):
        _match(m, leftOperand, value, key);
        final type = rightOperand.matchedValueType!;
        _match(m, rightOperand, _refined(value, type), key);
      case LogicalOrPattern():
        _matchEither(m, pattern, value, key);
      case RecordPattern():
        _matchRecord(m, pattern, value, key);
      case ObjectPattern():
        _matchObject(m, pattern, value, key);
      case ListPattern():
        _matchList(m, pattern, value, key);
      default:
        throw const _OutsideSlice();
    }
  }

  /// Leaves the match unless [test] holds.
  void _pass(_Matching m, ValueId test) {
    final known = switch (_current.definitions.lastOrNull) {
      (final id, IntLiteral(:final value)) when id == test => value,
      _ => null,
    };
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
  _Typed _narrowed(
    _Matching m,
    DartPattern pattern,
    _Typed value,
    DartType type,
  ) {
    final from = pattern.matchedValueType!;
    if (m.refuted == .throws) {
      return _refined(_checked(type, value, source: from), type);
    }
    if (element.library.typeSystem.isSubtypeOf(from, type)) return value;
    _pass(m, _hasType(value, type));
    return _refined(value, type);
  }

  /// A variable that several alternatives bind has its declared kind in each.
  void _bindPattern(PatternVariableElement v, _Typed value) {
    final shared = _shared(v) as VariableElement;
    _initialize(
      shared,
      shared == v
          ? value
          : _as(
              value,
              sources._declared(v.type) ?? (throw const _OutsideSlice()),
            ),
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

  void _matchConstant(
    _Matching m,
    Expression constant,
    _Typed value,
    _ReadKey key,
  ) {
    _Typed equal() => _boolean(_equality(_expression(constant), value));
    final result = value.kind is _Instances || value.kind == _Value.managed
        ? _once(m, _constantKey(key, constant), equal)
        : equal();
    _pass(m, result.word);
  }

  void _matchRelation(
    _Matching m,
    RelationalPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final op = pattern.operator.lexeme;
    _Typed compare() {
      final operand = _expression(pattern.operand);
      if (op == '==') return _boolean(_equality(value, operand));
      if (op == '!=') {
        return _boolean(_define(_isZero(_equality(value, operand))));
      }
      final result = _operate(pattern.element, op, value, operand);
      return _checked(element.library.typeProvider.boolType, result);
    }

    final result = _once(m, _relationalKey(key, pattern), compare);
    _pass(m, _as(result, _Value.boolean).word);
  }

  /// The right alternative is tried only if the left one fails. Both bind the
  /// same variables.
  void _matchEither(
    _Matching m,
    LogicalOrPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final misses = m.misses, refuted = m.refuted;
    m.misses = [];
    m.refuted = .leaves;
    final bound = (_PatternReads()..visit(pattern, key)).variables;
    final ways = <_Way>[];
    late List<Element> variables;
    void alternative(DartPattern p) => _normal(() {
      _match(m, p, value, key);
      variables = [...m.variables, ...bound.where(_locals.containsKey)];
      ways.add((_current, _values(variables), m.reads));
    });
    alternative(pattern.leftOperand);
    final missed = _retry(m);
    m.misses = misses;
    m.refuted = refuted;
    if (missed) alternative(pattern.rightOperand);
    if (ways.isEmpty) throw const _Abrupt();
    _meet(m, variables, ways);
  }

  void _matchRecord(
    _Matching m,
    RecordPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final names = [for (final f in pattern.fields) ?f.effectiveName]..sort();
    final shape = _Record(pattern.fields.length - names.length, names, [
      for (final _ in pattern.fields) _Value.managed,
    ]);
    final record = _shaped(m, value, shape);
    var position = 0;
    for (final f in pattern.fields) {
      final name = f.effectiveName ?? '\$${++position}';
      final field = _recordProperty(record, name)!;
      _match(m, f.pattern, field, _fieldKey(key, f));
    }
  }

  /// [value] as a record of the shape that a pattern has. Its fields keep
  /// what is known of them.
  _Typed _shaped(_Matching m, _Typed value, _Record shape) {
    final kind = value.kind;
    if (kind is _Record && kind.shape == shape.shape) {
      if (kind.nullable) _pass(m, _define(_isZero(_isNull(value)!)));
      return _as(value, kind.present);
    }
    if (kind != _Value.managed) {
      _pass(m, _literal(0));
      _unreachable();
    }
    _pass(m, _hasTag(value.word, sources._recordTag(shape)));
    return _unbox(value.word, shape);
  }

  void _matchObject(
    _Matching m,
    ObjectPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final object = _narrowed(m, pattern, value, pattern.type.type!);
    for (final f in pattern.fields) {
      final read = _fieldKey(key, f);
      final field = _once(m, read, () {
        final given = _property(
          object,
          null,
          f.effectiveName!,
          f.element,
          type: pattern.type.type,
        );
        return _refined(given, f.pattern.matchedValueType!);
      });
      _match(m, f.pattern, field, read);
    }
  }

  void _matchList(
    _Matching m,
    ListPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final list = _narrowed(m, pattern, value, pattern.requiredType!);
    final elements = pattern.elements, type = pattern.requiredType!;
    final provider = library.typeProvider;
    _Typed call(String name, List<_Typed> args, DartType result) => _send(
      list,
      _message(name == 'length' ? .getter : .method, name),
      [for (final a in args) (name: null, value: a)],
      result,
    );
    final rest = elements.indexWhere((e) => e is RestPatternElement);
    final fixed = elements.length - (rest < 0 ? 0 : 1);
    ValueId? length;
    if (rest < 0 || fixed > 0) {
      length = _once(
        m,
        _readKey(key, 'length'),
        () => call('length', const [], provider.intType),
      ).word;
      final count = _literal(fixed);
      _pass(
        m,
        _define(
          rest >= 0
              ? _not(IntLess(length, count))
              : fixed > 0
              ? WordEquals(length, count)
              : _not(IntLess(count, length)),
        ),
      );
    }
    for (final (i, (read, item)) in _elementKeys(key, elements).indexed) {
      if (item == null || item is WildcardPattern && item.type == null) {
        continue;
      }
      final element = _once(m, read, () {
        _Typed fromEnd(int count) => count == 0
            ? _integer(length!)
            : _integer(_define(IntSubtract(length!, _literal(count))));
        if (i == rest) {
          return call('sublist', [
            _number(i),
            if (i < fixed) fromEnd(fixed - i),
          ], type);
        }
        return call(
          '[]',
          [rest < 0 || i < rest ? _number(i) : fromEnd(elements.length - i)],
          list.kind is _Instances
              ? (scope.resolve(type) as InterfaceType).typeArguments.single
              : provider.dynamicType,
        );
      });
      _match(m, item, element, read);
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

  (_Block, List<ValueId>) _bringing(
    _Block block,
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
  _Typed _destructure(DartPattern pattern, Expression expression) {
    final value = _expression(expression);
    _destructured(pattern, value);
    return value;
  }

  void _destructured(DartPattern pattern, _Typed value) {
    final m = _Matching(
      const [],
      refuted: .throws,
      repeated: (_PatternReads()..visit(pattern, _matchedValue)).repeated,
    );
    _match(m, pattern, value);
    for (final (v, value) in m.assigned) {
      _variablePlace(v).write(value);
    }
  }

  /// Matches [value] and then tests the guard. Gives false if no value does
  /// both.
  bool _matches(_Matching m, GuardedPattern pattern, _Typed value) =>
      _normal(() {
        _match(m, pattern.pattern, value);
        if (pattern.whenClause case final guard?) {
          final test = _condition(guard.expression);
          final yes = _block(), no = _block();
          test.call(yes, no);
          m.misses.add((no, _values(m.variables), Map.of(m.reads)));
          _current = yes;
        }
        return true;
      }) ??
      false;
}

part of '../inference.dart';

/// A value that patterns are matched against.
final class const _Matched(
  /// Its type before anything more was found out.
  final TypeId type,

  /// Where it is known what was found out of it.
  final int slot, {

  /// The variable that has the same value, if there is one.
  final int source = Flow.noSlot,

  /// What [source] had when the value was taken from it. Once it has another
  /// value, nothing is learned of it.
  final int version = 0,

  /// Whether it has to match.
  final bool isCertain = false,
});

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1892-L2155)
extension on Inference {
  // Declarations and assignments.

  void _declarePattern(Node pattern, Node value, {required bool isFinal}) {
    final type = _patternValue(value, _patternContext(pattern));
    _bindPattern(pattern, type, isFinal: isFinal);
  }

  TypeId _assignPattern(Node node) {
    final pattern = _tree.leftNode(node);
    final type = _patternValue(_tree.rightNode(node), _patternContext(pattern));
    _bindPattern(pattern, type, assigns: true);
    return type;
  }

  /// The type of a [value] that a pattern takes apart, which is the method
  /// `call` of an object if the pattern needs a function.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1695-L1701)
  TypeId _patternValue(Node value, TypeId context) {
    final own = _use(value, context);
    if (_callOf(own, context) == TypeId.none) return own;
    // A variable can have a wider type than the one that it wants here.
    final type = _made(value, own, context);
    if (type != own) body.setCoerced(value, type);
    return type;
  }

  /// Matches a [pattern] that every value of [type] has to match.
  void _bindPattern(
    Node pattern,
    TypeId type, {
    bool assigns = false,
    bool isFinal = false,
  }) {
    final around = _missed, wasAssigning = _assigns;
    _assigns = assigns;
    _declaresFinal = isFinal;
    _match(pattern, _Matched(type, _flow.temporary(), isCertain: true));
    _assigns = wasAssigning;
    _declaresFinal = false;
    _missed = around;
  }

  /// The type that a pattern wants of the value that it takes apart.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1753-L1890)
  TypeId _patternContext(Node node) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    final down = _algebra.bounds.down;
    switch (_tree.kind(node)) {
      case .andPattern:
        return down(_patternContext(left), _patternContext(right));
      case .nullAssertPattern:
        return _types.nullable(_patternContext(left));
      case .variablePattern:
        final type = _tree.nodeAt(_tree.rightPlace(node), 1);
        return type.isNone ? TypeId.unknown : _reader.read(type);
      case .namePattern:
        final local = _locals.meaning(node);
        final isVariable =
            local != .none && _locals.kind(local) != .pattern ||
            local != .none && _locals.nodeOf(local) != node;
        return isVariable
            ? _flow.typeOf(local.index, _declaredType(node, local))
            : TypeId.unknown;
      case .listPattern:
        final types = _tree.leftPlace(node);
        final element = types != .none
            ? _reader.read(_tree.itemNode(types, 0))
            : _elementContext(_tree.rightPlace(node));
        return _types.interface(_program.headers.list, [element]);
      case .mapPattern:
        final types = _tree.leftPlace(node);
        if (types != .none) return _core('Map', _reader.readAll(types));
        final values = [
          for (final entry in _all(_tree.rightPlace(node)))
            _patternContext(_tree.rightNode(entry)),
        ];
        return _core('Map', [
          TypeId.unknown,
          values.fold(TypeId.unknown, down),
        ]);
      case .recordPattern:
        final positional = <TypeId>[], named = <NamedType>[];
        for (final field in _all(_tree.leftPlace(node))) {
          if (_tree.kind(field) == .fieldPattern) {
            final type = _patternContext(_tree.rightNode(field));
            named.add(NamedType(_fieldName(field), type));
          } else {
            positional.add(_patternContext(field));
          }
        }
        return _types.record(positional, named);
      case .objectPattern:
        return _reader.read(left);
      default:
        return TypeId.unknown;
    }
  }

  TypeId _elementContext(Place list) {
    var context = TypeId.unknown;
    for (final element in _all(list)) {
      var type = TypeId.unknown;
      if (_tree.kind(element) == .restPattern) {
        final rest = _tree.leftNode(element);
        if (rest.isNone) continue;
        final iterable = _program.coreClass('Iterable');
        type =
            _argumentsAs(_patternContext(rest), iterable)?.single ??
            TypeId.unknown;
      } else {
        type = _patternContext(element);
      }
      context = _algebra.bounds.down(context, type);
    }
    return context;
  }

  /// The name of the field that a pattern is for, which can be that of the
  /// variable in it.
  NameId _fieldName(Node field) {
    final name = _tree.leftName(field);
    if (name != .none) return name;
    var pattern = _tree.rightNode(field);
    while (true) {
      switch (_tree.kind(pattern)) {
        case .variablePattern || .namePattern:
          return _tree.leftName(pattern);
        case .nullCheckPattern || .nullAssertPattern || .castPattern:
          pattern = _tree.leftNode(pattern);
        default:
          _fail(field, 'field needs a name');
      }
    }
  }

  // Matching.

  void _miss(FlowState state) =>
      _missed = _missed == null ? state : _flow.join(_missed!, state);

  TypeId _typeOf(_Matched value) => _flow.typeOf(value.slot, value.type);

  /// Tells that [value] has to be one of [required] to match, and returns the better
  /// one of its own type and that.
  TypeId _require(Node node, _Matched value, TypeId required) {
    final own = _typeOf(value), nonNull = _subtypes.nonNull(own);
    for (final slot in [value.slot, _sourceOf(value)]) {
      if (_isKept(slot)) _flow.now = _flow.test(_flow.now, slot, required, own);
    }
    if (_subtypes.isSubtype(own, required)) return own;
    if (value.isCertain && _types.kind(own) != .dynamicType) {
      _fail(node, 'expected ${_text(required)}, found ${_text(own)}');
    }
    final type = _subtypes.isSubtype(nonNull, required) ? nonNull : required;
    final now = _flow.now;
    if (!value.isCertain && !_isSameInside(own, type)) {
      _miss(_narrowed(now, value, _flow.factor(own, type), own));
    }
    _flow.now = _narrowed(now, value, type, own);
    final better = _typeOf(value);
    return _subtypes.isSubtype(better, type) ? better : type;
  }

  /// Whether a value of [own] is one of [required] once what extension types
  /// stand for is in their place.
  bool _isSameInside(TypeId own, TypeId required) => _subtypes.isSubtype(
    _exhaustiveness.erased(own),
    _exhaustiveness.erased(required),
  );

  /// The variable that still has the same value as [value].
  int _sourceOf(_Matched value) =>
      value.source != Flow.noSlot &&
          _flow.version(value.source) == value.version
      ? value.source
      : Flow.noSlot;

  FlowState _narrowed(
    FlowState state,
    _Matched value,
    TypeId type,
    TypeId own,
  ) => _promoted(
    _promoted(state, value.slot, type, own),
    _sourceOf(value),
    type,
    _isLessNull(value, type, own) ? value.type : own,
  );

  /// Whether [own] is the type of [value] without null, and [type] is part of
  /// the latter only. An extension type that does not implement Object is a
  /// subtype of `Object?` and not of Object.
  bool _isLessNull(_Matched value, TypeId type, TypeId own) =>
      own != value.type &&
      !_subtypes.isSubtype(type, own) &&
      _subtypes.isSubtype(type, value.type) &&
      own == _subtypes.nonNull(value.type);

  /// Looks at a [pattern] where [value] is matched. If it can not match, what
  /// is known then is added to what is known where all of it did not.
  void _match(Node pattern, _Matched value) {
    final left = _tree.leftNode(pattern), right = _tree.rightNode(pattern);
    body.setType(pattern, _typeOf(value));
    if (value.isCertain && _isRefutable(pattern)) {
      _fail(pattern, 'pattern may not match');
    }
    switch (_tree.kind(pattern)) {
      case .orPattern:
        _matchEither(left, right, value);
        _requireSame(left, right);
      case .andPattern:
        _match(left, value);
        _match(right, value);
      case .castPattern:
        final type = _reader.read(right), own = _typeOf(value);
        body.setType(right, type);
        body.setCoerced(pattern, type);
        _flow.now = _narrowed(_flow.now, value, type, own);
        _match(
          left,
          _Matched(type, _flow.temporary(), isCertain: value.isCertain),
        );
      case .nullCheckPattern || .nullAssertPattern:
        final own = _typeOf(value), type = _subtypes.nonNull(own);
        final now = _flow.now;
        if (_tree.kind(pattern) == .nullCheckPattern &&
            _subtypes.canBeNull(own)) {
          _miss(now);
        }
        _flow.now = _narrowed(now, value, type, own);
        _match(left, value);
      case .variablePattern || .namePattern:
        _matchName(pattern, value);
      case .listPattern:
        _matchList(pattern, value);
      case .mapPattern:
        _matchMap(pattern, value);
      case .recordPattern:
        _matchRecord(pattern, value);
      case .objectPattern:
        _matchObject(pattern, value);
      case .constantPattern:
        _matchConstant(left, value);
      default:
        _matchRelation(pattern, left, value);
    }
  }

  void _matchEither(Node left, Node right, _Matched value) {
    final around = _missed;
    _flow.now = _flow.now.split;
    _missed = null;
    _match(left, value);
    final matched = _flow.now;
    final missed = _missed ?? matched.unreachable;
    _missed = null;
    _flow.now = missed;
    _match(right, value);
    _flow.now = _flow.join(matched, _flow.now).unsplit;
    final rest = _missed?.unsplit;
    _missed = around;
    if (rest != null) _miss(rest);
  }

  void _matchName(Node pattern, _Matched value) {
    final local = _locals.meaning(pattern);
    if (_tree.kind(pattern) == .namePattern &&
        _tree.leftName(pattern) == .wildcard) {
      return;
    }
    if (local == .none && _assigns) {
      _fail(pattern, 'expected a local variable');
    }
    if (local == .none || !_assigns && _isRead(pattern, local)) {
      return _matchConstant(pattern, value);
    }
    if (_assigns) {
      final declared = _declaredType(pattern, local);
      if (_flow.whyUnwritable(local) case final why?) _fail(pattern, why);
      return _flow.assign(local, _taken(pattern, value, declared));
    }
    final type = _tree.kind(pattern) == .variablePattern
        ? _tree.nodeAt(_tree.rightPlace(pattern), 1)
        : Node.none;
    if (_locals.name(local) == .wildcard && type.isNone) return;
    final written = type.isNone ? null : _reader.read(type);
    final own = written == null
        ? _typeOf(value)
        : _requireVariable(pattern, value, written);
    final declared = written ?? _variableType(own);
    body.setCoerced(pattern, declared);
    _flow.declare(
      local,
      declared,
      isInitialized: true,
      modifiers: _declaresFinal
          ? .isFinal
          : _tree.kind(pattern) == .variablePattern
          ? _tree.modifiersAt(_tree.rightPlace(pattern), 0)
          : .none,
    );
    _initialize(local, own, declared);
  }

  /// Whether a name in a pattern stands for the value of a constant variable.
  bool _isRead(Node pattern, LocalId local) =>
      _tree.kind(pattern) == .namePattern && _locals.kind(local) != .pattern;

  void _matchConstant(Node constant, _Matched value) {
    final own = _typeOf(value), before = _flow.now;
    final TypeId type;
    if (_tree.kind(constant) == .namePattern) {
      _slot = Flow.noSlot;
      final known = _name(constant);
      type = _types.kind(known) == .function
          ? _specialized(constant, known, own)
          : known;
      body.setCoerced(constant, type);
    } else {
      type = _infer(constant, own);
    }
    _flow.forgetCondition();
    _flow.now = before;
    if (_subtypes.isNull(type)) {
      _miss(_narrowed(before, value, _subtypes.nonNull(own), own));
      if (!_canBeNull(own)) _flow.now = before.unreachable;
    } else {
      _miss(before);
    }
  }

  void _matchRelation(Node pattern, Node operand, _Matched value) {
    final own = _typeOf(value), before = _flow.now, kind = _tree.kind(pattern);
    final isEquality = kind == .equalPattern || kind == .notEqualPattern;
    final name =
        _program.operators[switch (kind) {
          .lessPattern => Kind.less,
          .greaterPattern => Kind.greater,
          .lessEqualPattern => Kind.lessEqual,
          .greaterEqualPattern => Kind.greaterEqual,
          _ => Kind.equal,
        }]!;
    final member = _find(pattern, own, name, .get);
    body.setMeaning(pattern, Meaning.member(member));
    var wanted = TypeId.unknown;
    if (_types.kind(member.type) == .function) {
      final shape = _types.shapeOf(member.type);
      if (_types.kind(shape.result) != .dynamicType &&
          !_subtypes.isSubtype(shape.result, _bool)) {
        _fail(pattern, 'operator does not return bool');
      }
      wanted = shape.positional(0);
      if (isEquality) wanted = _types.nullable(wanted);
    }
    final type = _coerce(operand, _inferCompared(operand, own, wanted), wanted);
    _flow.forgetCondition();
    _flow.now = before;
    if (!isEquality || !_subtypes.isNull(type)) return _miss(before);
    final some = _narrowed(before, value, _subtypes.nonNull(own), own);
    final isNull = _canBeNull(own) ? before : before.unreachable;
    _miss(kind == .equalPattern ? some : isNull);
    _flow.now = kind == .equalPattern ? isNull : some;
  }

  // Values with parts.

  _Matched _part(TypeId type, _Matched whole) =>
      _Matched(type, _flow.temporary(), isCertain: whole.isCertain);

  void _matchList(Node pattern, _Matched value) {
    final own = _subtypes.nonNull(_typeOf(value));
    final types = _tree.leftPlace(pattern);
    final list = _program.headers.list;
    final element = types != .none
        ? _reader.read(_tree.itemNode(types, 0))
        : _argumentsAs(own, list)?.single ??
              (_types.kind(own) == .dynamicType
                  ? TypeId.dynamicType
                  : _program.headers.objectOrNull);
    final type = _types.interface(list, [element]);
    _setArguments(pattern, [element]);
    _require(pattern, value, type);
    final elements = _all(_tree.rightPlace(pattern));
    final isAny =
        elements.length == 1 && _tree.kind(elements.single) == .restPattern;
    // It can have another length.
    if (!isAny && !value.isCertain) _miss(_flow.now);
    for (final part in elements) {
      if (_tree.kind(part) != .restPattern) {
        _match(part, _part(element, value));
      } else if (!_tree.leftNode(part).isNone) {
        _match(_tree.leftNode(part), _part(type, value));
      }
    }
  }

  void _matchMap(Node pattern, _Matched value) {
    final own = _subtypes.nonNull(_typeOf(value));
    final types = _tree.leftPlace(pattern);
    final map = _program.coreClass('Map');
    final other = _types.kind(own) == .dynamicType
        ? TypeId.dynamicType
        : _program.headers.objectOrNull;
    final known = types != .none
        ? _reader.readAll(types)
        : _argumentsAs(own, map);
    if (known?.length case final count? when count != 2) {
      _fail(pattern, 'expected 2 type arguments');
    }
    final [key, item] = known ?? [other, other];
    _setArguments(pattern, [key, item]);
    _require(pattern, value, _types.interface(map, [key, item]));
    if (!value.isCertain) _miss(_flow.now);
    for (final entry in _all(_tree.rightPlace(pattern))) {
      _infer(_tree.leftNode(entry), known == null ? TypeId.unknown : key);
      _flow.forgetCondition();
      _match(_tree.rightNode(entry), _part(item, value));
    }
  }

  void _matchRecord(Node pattern, _Matched value) {
    final object = _program.headers.objectOrNull;
    final isDynamic = _types.kind(_typeOf(value)) == .dynamicType;
    final fields = _all(_tree.leftPlace(pattern));
    final positional = <Node>[], named = <Node>[];
    for (final field in fields) {
      (_tree.kind(field) == .fieldPattern ? named : positional).add(field);
    }
    final type = _types.record(
      [for (final _ in positional) object],
      [for (final field in named) NamedType(_fieldName(field), object)],
    );
    final own = _program.lookup.interfaceOf(_require(pattern, value, type));
    final fits = _types.kind(own) == .record;
    final other = isDynamic ? TypeId.dynamicType : object;
    var position = 0;
    for (final field in fields) {
      final isNamed = _tree.kind(field) == .fieldPattern;
      final part = isDynamic || !fits
          ? other
          : isNamed
          ? _namedIn(own, _fieldName(field))
          : _types.typeAt(own, position);
      if (!isNamed) position++;
      _match(isNamed ? _tree.rightNode(field) : field, _part(part, value));
    }
  }

  void _matchObject(Node pattern, _Matched value) {
    final type = _objectType(_tree.leftNode(pattern), _typeOf(value));
    final own = _require(pattern, value, type);
    body.setCoerced(pattern, type);
    for (final field in _all(_tree.rightPlace(pattern))) {
      final name = _fieldName(field);
      final member = _find(field, type, name, .get);
      body.setMeaning(field, Meaning.member(member));
      final isPromotable =
          member.kind == .instance && _program.promotable.contains(member.id);
      final slot = isPromotable
          ? _flow.property(value.slot, member.id)
          : _flow.temporary();
      final around = _sourceOf(value);
      final source = isPromotable && around != Flow.noSlot
          ? _flow.property(around, member.id)
          : Flow.noSlot;
      _match(
        _tree.rightNode(field),
        _Matched(
          member.type,
          slot,
          source: source,
          version: _flow.version(source),
          isCertain: value.isCertain,
        ),
      );
    }
    assert(own != TypeId.none);
  }

  /// The type of an object pattern. If its type arguments are left out, they
  /// are those that a value of [matched] can have.
  TypeId _objectType(Node node, TypeId matched) {
    final written = _reader.read(node);
    if (_tree.rightPlace(node) != .none) return written;
    final id = _declared(node), headers = _program.headers;
    final (_, count) = headers.variablesOf(id);
    if (id == .none || count == 0) return written;
    final (first, variables) = _program.renewed(id);
    final constraints = _constraints(first, count);
    constraints.match(headers.typeOf(id, variables), matched);
    final arguments = constraints.solve(List.filled(count, TypeId.unknown));
    return headers.typeOf(id, arguments);
  }

  /// The declaration that a type names.
  DeclarationId _declared(Node type) {
    if (_tree.kind(type) == .namedType) {
      final meaning = _meaningOf(type, _tree.leftName(type), .get);
      return meaning.kind == .static ? meaning.declaration : .none;
    }
    if (_tree.kind(type) != .prefixedType) return .none;
    final names = _tree.leftPlace(type);
    return _program.scopes.findIn(
      _library,
      NameId(_tree.field(names, 0)),
      NameId(_tree.field(names, 1)),
      at: (_file, type),
    );
  }
}

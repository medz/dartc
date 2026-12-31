part of '../inference.dart';

extension _Expressions on Inference {
  /// The type of an expression where one of the type [context] is wanted, but
  /// before it is made to have that.
  TypeId _infer(Node node, TypeId context) {
    final kind = _tree.kind(node);
    _slot = Flow.noSlot;
    _flow.forgetCondition();
    var type = switch (kind) {
      .name => _name(node),
      .shorthand => _inShorthand(node, context, () => _shorthand(node)),
      .property ||
      .nullProperty ||
      .element ||
      .nullElement ||
      .call ||
      .notNull ||
      .instantiate => _selected(node, context),
      .parenthesized => _infer(_tree.leftNode(node), context),
      .constant => _constant(node, context),
      .create => _create(node, context),
      .function => _closure(node, context),
      .cascade || .nullCascade => _cascade(node, context),
      .cascadeTarget => _cascadeTarget(),
      .switchExpression => _switchExpression(node, context),
      .assignPattern => _assignPattern(node),
      _ when kind.isAssignment || kind.isIncrement => _assignment(
        node,
        context,
      ),
      _ when kind.index <= Kind.record.index => _literal(node, kind, context),
      _ => _operation(node, kind, context),
    };
    if (_types.kind(type) == .function) {
      type = _specialized(node, type, context);
    } else if (_types.kind(type) == .nullable &&
        _types.kind(_types.partOf(type)) == .function) {
      type = _types.nullable(_specialized(node, _types.partOf(type), context));
    }
    body.setType(node, type);
    if (!_isCondition(kind) && !_isNullTest(node)) _flow.forgetCondition();
    if (!_hasSlot(kind)) _slot = Flow.noSlot;
    if (_subtypes.isBottom(type)) {
      _flow.forgetCondition();
      _flow.now = _flow.now.unreachable;
    }
    return type;
  }

  /// The type of an expression whose value is used, so that there has to be
  /// one.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L22858-L23024)
  TypeId _use(Node node, TypeId context) {
    final type = _infer(node, context);
    if (type == TypeId.voidType) _fail(node, Inference._noValue);
    return type;
  }

  static bool _isCondition(Kind kind) => switch (kind) {
    .name || .parenthesized || .trueLiteral || .falseLiteral => true,
    .not || .either || .both || .equal || .notEqual => true,
    .isType || .isNotType || .conditional => true,
    _ => false,
  };

  static bool _hasSlot(Kind kind) => switch (kind) {
    .name || .property || .parenthesized || .thisExpression => true,
    .cascadeTarget || .superExpression => true,
    _ => false,
  };

  /// The type of an expression whose value has to be one of [type].
  TypeId _inferAs(Node node, TypeId type) =>
      _coerce(node, _infer(node, type), type);

  /// Makes a value of the type [own] one of [wanted], where the language does
  /// that on its own.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1186-L1221)
  TypeId _coerce(Node node, TypeId own, TypeId wanted) {
    if (wanted == TypeId.unknown) return own;
    if (own != TypeId.voidType && _subtypes.isSubtype(own, wanted)) return own;
    if (own == TypeId.voidType && wanted == own) return own;
    final type = _coerced(node, own, wanted);
    body.setCoerced(node, type);
    return type;
  }

  /// The type that a value of the type [own] is made to have, which has to be
  /// one of [wanted].
  TypeId _coerced(Node node, TypeId own, TypeId wanted) {
    if (own == TypeId.voidType && wanted != own) {
      _fail(node, Inference._noValue);
    }
    final type = _made(node, own, wanted);
    if (!_subtypes.isSubtype(type, wanted)) {
      final text = _text(wanted);
      _fail(node, 'expected $text, found ${_text(own)}');
    }
    return type;
  }

  TypeId _made(Node node, TypeId own, TypeId wanted) {
    if (_subtypes.isSubtype(own, wanted)) return own;
    if (_types.kind(own) == .dynamicType) return wanted;
    final call = _callOf(own, wanted);
    return call == TypeId.none ? own : _specialized(node, call, wanted);
  }

  /// The type of the method `call` if a function is [wanted] and [own] is that
  /// of an object with one.
  TypeId _callOf(TypeId own, TypeId wanted) {
    final base = _baseOf(wanted);
    final isFunction =
        _types.kind(base) == .function ||
        _types.kind(base) == .interface &&
            _types.classOf(base) == _program.headers.function;
    final known = _program.lookup.interfaceOf(own);
    if (!isFunction || _types.kind(known) != .interface) return TypeId.none;
    final member = _program.lookup.find(own, .call, .get, _file);
    final isMethod = member.id != .none && _declarations.isMethod(member.id);
    return isMethod ? member.type : TypeId.none;
  }

  /// [type] without null and without a future around.
  TypeId _baseOf(TypeId type) => switch (_types.kind(type)) {
    .nullable || .futureOr => _baseOf(_types.partOf(type)),
    _ => type,
  };

  FunctionShape? _functionIn(TypeId wanted) {
    final base = _baseOf(wanted);
    return _types.kind(base) == .function ? _types.shapeOf(base) : null;
  }

  /// The type of a generic function with the type arguments that a function of
  /// the type [context] has to have.
  TypeId _specialized(Node node, TypeId type, TypeId context) {
    final solved = _solved(type, context);
    if (solved == null) return type;
    body.setInstantiation(node, solved.arguments);
    return solved.type;
  }

  /// [_specialized] before the context is all known.
  TypeId _fitted(TypeId type, TypeId context) =>
      _solved(type, context)?.type ?? type;

  ({TypeId type, List<TypeId> arguments})? _solved(
    TypeId type,
    TypeId context,
  ) {
    if (_types.shapeOf(type).variableCount == 0) return null;
    final wanted = _functionIn(context);
    if (wanted == null || wanted.variableCount > 0) return null;
    final (first, variables) = _program.opened(type);
    final count = variables.length;
    final constraints = _constraints(first, count);
    final open = _types.instantiate(type, variables);
    if (!constraints.match(open, wanted.type)) return null;
    final arguments = constraints.solve(List.filled(count, TypeId.unknown));
    if (_misfit(type, arguments) != null) return null;
    return (type: _types.instantiate(type, arguments), arguments: arguments);
  }

  /// Requires that the type [arguments] keep to the bounds of the function
  /// [type].
  void _requireBounds(Node node, TypeId type, List<TypeId> arguments) {
    if (_misfit(type, arguments) case (final argument, final bound)?) {
      final text = _text(argument);
      _fail(
        node,
        'type argument $text does not match its bound ${_text(bound)}',
      );
    }
  }

  /// The first of the type [arguments] that does not keep to its bound in the
  /// function [type], with that bound.
  (TypeId, TypeId)? _misfit(TypeId type, List<TypeId> arguments) {
    final shape = _types.shapeOf(type);
    for (final (index, argument) in arguments.indexed) {
      final bound = _types.open(shape.bound(index), arguments);
      if (!_subtypes.isSubtype(argument, bound)) return (argument, bound);
    }
    return null;
  }

  TypeId _constant(Node node, TypeId context) =>
      _inConstant(() => _infer(_tree.leftNode(node), _closed(context)));

  T _inConstant<T>(T Function() infer, {bool isConstant = true}) {
    final around = _isConstant;
    _isConstant = around || isConstant;
    final result = infer();
    _isConstant = around;
    return result;
  }

  /// The type arguments that were found, without the type parameters around if
  /// they are those of a constant.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L891-L909)
  List<TypeId> _allowed(List<TypeId> arguments) =>
      _isConstant ? arguments.map(_closed).toList() : arguments;

  TypeId _closed(TypeId type) =>
      _algebra.closures.leastWithout(type, const VariableId(0), 1 << 30);

  // Literals.

  /// Requires that there is a number that is exactly the literal [node].
  void _requireNumber(Node node, {required bool isDouble}) {
    final numbers = NumberReader(_tree.source), start = _tree.start(node);
    if (isDouble) {
      if (numbers.whole(start) == null) _fail(node, NumberReader.tooPrecise);
    } else if (numbers.integer(start, isNegated: _negated == node) == null) {
      _fail(node, NumberReader.tooLarge);
    }
  }

  TypeId _literal(Node node, Kind kind, TypeId context) {
    switch (kind) {
      case .integer:
        // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1250-L1284)
        final isDouble =
            _isSchemaSubtype(_double, context) &&
            !_isSchemaSubtype(_int, context);
        _requireNumber(node, isDouble: isDouble);
        return isDouble ? _double : _int;
      case .floating:
        return _double;
      case .string:
        return _string;
      case .interpolation:
        final parts = _tree.leftPlace(node);
        for (var i = 1; i < _tree.count(parts); i += 2) {
          _use(_tree.itemNode(parts, i), TypeId.unknown);
        }
        return _string;
      case .adjacentStrings:
        eachPart(_tree, node, (part) => _infer(part, TypeId.unknown));
        return _string;
      case .symbol:
        return _core('Symbol');
      case .nullLiteral:
        return TypeId.nullType;
      case .trueLiteral:
        _flow.setCondition(_flow.now, _flow.now.unreachable);
        return _bool;
      case .falseLiteral:
        _flow.setCondition(_flow.now.unreachable, _flow.now);
        return _bool;
      case .thisExpression || .superExpression:
        _slot = Flow.self;
        return _thisType;
      case .list:
        return _list(node, context);
      case .setOrMap:
        return _setOrMap(node, context);
      case .record:
        return _record(node, context);
      default:
        _fail(node, 'expected an expression');
    }
  }

  /// Whether a value of [type] is one that [schema] wants, whatever its open
  /// parts are.
  bool _isSchemaSubtype(TypeId type, TypeId schema) =>
      schema == TypeId.unknown ||
      _subtypes.isSubtype(type, _algebra.closures.greatest(schema));

  TypeId _record(Node node, TypeId context) {
    final list = _tree.leftPlace(node);
    final wanted = _types.kind(context) == .nullable
        ? _types.partOf(context)
        : context;
    final count = _tree.count(list);
    var positionalCount = 0;
    for (var i = 0; i < count; i++) {
      if (_tree.kind(_tree.itemNode(list, i)) != .named) positionalCount++;
    }
    final fits =
        _types.kind(wanted) == .record &&
        _types.positionalFields(wanted) == positionalCount &&
        _types.namedFields(wanted) == count - positionalCount;
    final positional = <TypeId>[], named = <NamedType>[];
    for (var i = 0; i < count; i++) {
      final field = _tree.itemNode(list, i);
      if (_tree.kind(field) == .named) {
        final name = _tree.leftName(field);
        final type = _inferField(
          _tree.rightNode(field),
          fits ? _namedIn(wanted, name) : TypeId.unknown,
        );
        named.add(NamedType(name, type));
      } else {
        final type = fits
            ? _types.typeAt(wanted, positional.length)
            : TypeId.unknown;
        positional.add(_inferField(field, type));
      }
    }
    return _types.record(positional, named);
  }

  TypeId _namedIn(TypeId record, NameId name) {
    for (var i = 0; i < _types.namedFields(record); i++) {
      final field = _types.namedField(record, i);
      if (field.name == name) return field.type;
    }
    return TypeId.unknown;
  }

  /// The type of a field. If one of a certain type is wanted, it is made one.
  TypeId _inferField(Node node, TypeId context) {
    final type = _infer(node, context);
    if (type == TypeId.voidType) _fail(node, Inference._noValue);
    if (context == TypeId.unknown) return type;
    // What does not fit is left to the place where the record is.
    final made = _made(node, type, _algebra.closures.greatest(context));
    if (made != type) body.setCoerced(node, made);
    return made;
  }

  TypeId _inferElement(Node node, TypeId context) {
    final type = _infer(node, context);
    return context == TypeId.unknown
        ? type
        : _coerce(node, type, _algebra.closures.greatest(context));
  }

  // Values of more than one expression.

  /// The type of what is one of the [types].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1563-L1580)
  TypeId _oneOf(List<TypeId> types, TypeId context) {
    final type = types.reduce(_algebra.bounds.up);
    if (context == TypeId.unknown) return type;
    final wanted = _algebra.closures.greatest(context);
    if (_subtypes.isSubtype(type, wanted)) return type;
    return types.every((type) => _subtypes.isSubtype(type, wanted))
        ? wanted
        : type;
  }
}

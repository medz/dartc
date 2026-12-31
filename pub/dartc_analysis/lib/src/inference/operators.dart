part of '../inference.dart';

extension on Inference {
  TypeId _operation(Node node, Kind kind, TypeId context) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (kind) {
      case .not:
        _inferAs(left, _bool);
        _flow.invert();
        return _bool;
      case .both || .either:
        return _logical(left, right, isBoth: kind == .both);
      case .ifNull:
        return _ifNull(left, right, context);
      case .conditional:
        return _conditional(node, context);
      case .equal || .notEqual:
        return _equality(node, left, right, isEqual: kind == .equal);
      case .isType || .isNotType:
        return _typeTest(left, right, isPositive: kind == .isType);
      case .asType:
        final own = _infer(left, TypeId.unknown), type = _reader.read(right);
        body.setType(right, type);
        _promote(_slot, type, own);
        return type;
      case .awaiting:
        return _await(node, left, context);
      case .throwing:
        _inferAs(left, _program.headers.objectType);
        return TypeId.never;
      case .negate || .complement:
        return _prefixed(node, kind, left, context);
      default:
        final name = _program.operators[kind]!;
        if (_extended(left) case final extension?) {
          final type = _extensionMember(node, extension, name, .get);
          return _applied(node, type, [right], TypeId.unknown);
        }
        final own = _use(left, TypeId.unknown);
        return _binary(node, own, name, right, context);
    }
  }

  /// Tells that the value of [slot] was found to have [type].
  void _promote(int slot, TypeId type, TypeId own) {
    if (_isKept(slot)) {
      _flow.now = _flow.promote(_flow.now, slot, type, own);
    }
  }

  /// Whether what is known of the value in [slot] is kept.
  bool _isKept(int slot) => slot != Flow.noSlot && slot != Flow.self;

  FlowState _promoted(FlowState state, int slot, TypeId type, TypeId own) =>
      _isKept(slot) ? _flow.promote(state, slot, type, own) : state;

  TypeId _logical(Node left, Node right, {required bool isBoth}) {
    _flow.now = _flow.now.split;
    _inferAs(left, _bool);
    final whenTrue = _flow.ifTrue, whenFalse = _flow.ifFalse;
    _flow.now = isBoth ? whenTrue : whenFalse;
    _flow.forgetCondition();
    _inferAs(right, _bool);
    isBoth
        ? _flow.setCondition(
            _flow.ifTrue.unsplit,
            _flow.join(whenFalse, _flow.ifFalse).unsplit,
          )
        : _flow.setCondition(
            _flow.join(whenTrue, _flow.ifTrue).unsplit,
            _flow.ifFalse.unsplit,
          );
    return _bool;
  }

  TypeId _ifNull(Node left, Node right, TypeId context) {
    final own = _use(left, _types.nullable(context)), slot = _slot;
    final before = _flow.now.split, nonNull = _subtypes.nonNull(own);
    var present = _promoted(before, slot, nonNull, own);
    if (_subtypes.isAlwaysNull(own)) present = present.unreachable;
    _flow.now = _canBeNull(own) ? before : before.unreachable;
    final other = _infer(right, context == TypeId.unknown ? own : context);
    _flow.now = _flow.join(_flow.now, present).unsplit;
    return _oneOf([nonNull, other], context);
  }

  TypeId _conditional(Node node, TypeId context) {
    final parts = _tree.rightPlace(node);
    _flow.now = _flow.now.split;
    _inferAs(_tree.leftNode(node), _bool);
    final whenFalse = _flow.ifFalse;
    _flow.now = _flow.ifTrue;
    _flow.forgetCondition();
    final then = _infer(_tree.nodeAt(parts, 0), context);
    final now = _flow.now, ifTrue = _flow.ifTrue, ifFalse = _flow.ifFalse;
    _flow.now = whenFalse;
    _flow.forgetCondition();
    final otherwise = _infer(_tree.nodeAt(parts, 1), context);
    final after = _flow.join(now, _flow.now).unsplit;
    _flow.setCondition(
      _flow.join(ifTrue, _flow.ifTrue).unsplit,
      _flow.join(ifFalse, _flow.ifFalse).unsplit,
    );
    _flow.now = after;
    return _oneOf([then, otherwise], context);
  }

  /// Whether a value of [type] can be null, as far as the version of the
  /// language believes the type.
  bool _canBeNull(TypeId type) =>
      !_tree.version.trustsTypes || _subtypes.canBeNull(type);

  bool _isNullLiteral(Node node) => switch (_tree.kind(node)) {
    .nullLiteral => true,
    .parenthesized => _isNullLiteral(_tree.leftNode(node)),
    _ => false,
  };

  TypeId _equality(Node node, Node left, Node right, {required bool isEqual}) {
    final own = _use(left, TypeId.unknown), slot = _slot;
    final name = _program.operators[Kind.equal]!;
    final member = _program.lookup.find(own, name, .get, _file);
    body.setMeaning(node, Meaning.member(member));
    final wanted = member.kind == .instance
        ? _types.nullable(_types.shapeOf(member.type).positional(0))
        : TypeId.unknown;
    final other = _inferCompared(right, own, wanted);
    if (wanted != TypeId.unknown) _coerce(right, other, wanted);
    _compare(left, own, slot, right, other, _slot);
    if (!isEqual) _flow.invert();
    return _bool;
  }

  /// Learns what it tells whether the operands [left] and [right] are the same,
  /// which have the types [own] and [other].
  void _compare(
    Node left,
    TypeId own,
    int slot,
    Node right,
    TypeId other,
    int otherSlot,
  ) {
    final after = _flow.now;
    _flow.forgetCondition();
    final isNull = _subtypes.isAlwaysNull(own);
    final isOtherNull = _subtypes.isAlwaysNull(other);
    if (isNull && isOtherNull) {
      _flow.setCondition(after, after.unreachable);
    } else if (isNull && !_canBeNull(other) ||
        isOtherNull && !_canBeNull(own)) {
      _flow.setCondition(after.unreachable, after);
    } else if (_isNullLiteral(left)) {
      final some = _promoted(after, otherSlot, _subtypes.nonNull(other), other);
      if (_subtypes.canBeNull(other)) _flow.setCondition(after, some);
    } else if (_isNullLiteral(right)) {
      final some = _promoted(after, slot, _subtypes.nonNull(own), own);
      if (_subtypes.canBeNull(own)) _flow.setCondition(after, some);
    }
    _flow.now = after;
  }

  TypeId _typeTest(Node left, Node right, {required bool isPositive}) {
    final own = _use(left, TypeId.unknown), slot = _slot;
    final type = _reader.read(right);
    body.setType(right, type);
    if (_isKept(slot)) _flow.now = _flow.test(_flow.now, slot, type, own);
    final after = _flow.now;
    _subtypes.isBottom(own)
        ? _flow.setCondition(after.unreachable, after)
        : _flow.setCondition(
            _promoted(after, slot, type, own),
            _promoted(after, slot, _flow.factor(own, type), own),
          );
    if (!isPositive) _flow.invert();
    return _bool;
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1403-L1442)
  TypeId _await(Node node, Node operand, TypeId context) {
    final wanted = switch (_types.kind(context)) {
      .futureOr => context,
      .nullable when _types.kind(_types.partOf(context)) == .futureOr =>
        context,
      // [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1405-L1420)
      .dynamicType || .unknown => _types.futureOr(TypeId.unknown),
      _ => _types.futureOr(context),
    };
    if (node == _unused) _unused = operand;
    final type = _use(operand, wanted);
    if (!_canWaitFor(type)) {
      _fail(node, 'cannot await an extension type that is not a Future');
    }
    _suspend();
    return _flattened(type);
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L886-L898)
  bool _canWaitFor(TypeId type) => switch (_types.kind(type)) {
    .nullable => _canWaitFor(_types.partOf(type)),
    .promoted => _canWaitFor(_types.promotionOf(type)),
    .variable => _canWaitFor(_types.boundOf(_types.variableOf(type))),
    .interface =>
      _declarations.kind(_types.classOf(type)) != .extensionType ||
          _argumentsAs(type, _program.headers.future) != null,
    _ => true,
  };

  /// The type of the value of a future of [type], or [type] if it is none.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L11598-L11682)
  TypeId _flattened(TypeId type) => _completionOf(type) ?? type;

  /// What a value of [type] completes with if that derives a future.
  TypeId? _completionOf(TypeId type) {
    switch (_types.kind(type)) {
      case .nullable:
        final own = _completionOf(_types.partOf(type));
        return own == null ? null : _types.nullable(own);
      case .futureOr:
        return _types.partOf(type);
      case .promoted:
        return _completionOf(_types.promotionOf(type)) ??
            _flattened(_types.variable(_types.variableOf(type)));
      case .variable:
        return _completionOf(_types.boundOf(_types.variableOf(type)));
      case .interface:
        return _argumentsAs(type, _program.headers.future)?.single;
      default:
        return null;
    }
  }

  TypeId _prefixed(Node node, Kind kind, Node operand, TypeId context) {
    final name = kind == .negate ? NameId.negate : _names.add('~');
    if (_extended(operand) case final extension?) {
      final type = _extensionMember(node, extension, name, .get);
      return _applied(node, type, const [], context);
    }
    // The minus of a number is a part of it.
    final isNumber =
        kind == .negate &&
        (_tree.kind(operand) == .integer || _tree.kind(operand) == .floating);
    if (isNumber) _negated = operand;
    final own = _use(operand, isNumber ? context : TypeId.unknown);
    final member = _find(node, own, name, .get);
    body.setMeaning(node, Meaning.member(member));
    return _types.kind(member.type) == .function
        ? _types.shapeOf(member.type).result
        : member.type;
  }

  /// The type of what the operator [name] of a value of [own] returns for the
  /// value of [right].
  TypeId _binary(
    Node node,
    TypeId own,
    NameId name,
    Node right,
    TypeId context,
  ) {
    final member = _find(node, own, name, .get);
    body.setMeaning(node, Meaning.member(member));
    if (_types.kind(member.type) != .function) {
      _use(right, TypeId.unknown);
      return member.type;
    }
    final shape = _types.shapeOf(member.type), wanted = shape.positional(0);
    final isNumber = _isArithmetic(name) && _isNumbers(own, member.id);
    final other = _coerce(
      right,
      _infer(right, isNumber ? _operandContext(own, context) : wanted),
      wanted,
    );
    return isNumber ? _numberOf(own, other) : shape.result;
  }

  bool _isNumber(TypeId type) =>
      !_subtypes.isBottom(type) && _subtypes.isSubtype(type, _num);

  /// Whether the member [id] of a number of [type] is that of a number, and not
  /// one that an extension type has instead.
  bool _isNumbers(TypeId type, DeclarationId id) =>
      _isNumber(type) &&
      (id == .none ||
          _declarations.kind(_declarations.ownerOf(id)) != .extensionType);

  bool _isArithmetic(NameId name) =>
      name == _program.operators[Kind.add] ||
      name == _program.operators[Kind.subtract] ||
      name == _program.operators[Kind.multiply] ||
      name == _program.operators[Kind.modulo] ||
      name == _names.add('remainder');

  /// The type that is wanted of the second operand of an arithmetic operator.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/number-operation-typing.md#L104-L116)
  TypeId _operandContext(TypeId own, TypeId context) {
    if (_isSchemaSubtype(_num, context)) return _num;
    if (_isSchemaSubtype(_int, context) && _subtypes.isSubtype(own, _int)) {
      return _int;
    }
    if (_isSchemaSubtype(_double, context) &&
        !_subtypes.isSubtype(own, _double)) {
      return _double;
    }
    return _num;
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/number-operation-typing.md#L74-L82)
  TypeId _numberOf(TypeId own, TypeId other) {
    if (_subtypes.isSubtype(own, _double)) return _double;
    if (_subtypes.isBottom(other)) return _num;
    if (_subtypes.isSubtype(other, _double)) return _double;
    final areWhole =
        _subtypes.isSubtype(own, _int) && _subtypes.isSubtype(other, _int);
    return areWhole ? _int : _num;
  }
}

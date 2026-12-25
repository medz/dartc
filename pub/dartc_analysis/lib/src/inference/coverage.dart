part of '../inference.dart';

/// Tells which values patterns match, by the types that were found for them.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/exhaustiveness.md#L376-L600)
extension on Inference {
  /// Whether one of the [cases] matches, whatever the value of [type] is. One
  /// with a guard does not count.
  bool _haveAll(TypeId type, List<Node> cases) {
    final spaces = [
      for (final own in cases)
        if (_tree.kind(own) != .guarded) ..._spacesOf(own),
    ];
    return _exhaustiveness.isCovered(type, spaces);
  }

  Never _failUncovered(Node node) =>
      _fail(node, 'No case matches some of the values.');

  List<Space> _spacesOf(Node pattern) {
    final left = _tree.leftNode(pattern), right = _tree.rightNode(pattern);
    final anything = [Space(_program.headers.objectOrNull)];
    switch (_tree.kind(pattern)) {
      case .orPattern:
        return [..._spacesOf(left), ..._spacesOf(right)];
      case .andPattern:
        return _exhaustiveness.intersection(_spacesOf(left), _spacesOf(right));
      case .castPattern:
        final spaces = _spacesOf(left), type = body.coerced(pattern);
        if (_exhaustiveness.isCovered(type, spaces)) return anything;
        return [
          ...spaces,
          if (_subtypes.isObject(type)) const Space(TypeId.nullType),
        ];
      case .nullCheckPattern:
        return [
          for (final space in _spacesOf(left))
            if (!_subtypes.isNull(space.type))
              Space(
                _subtypes.nonNull(space.type),
                restriction: space.restriction,
                parts: space.parts,
              ),
        ];
      case .nullAssertPattern:
        return [..._spacesOf(left), const Space(TypeId.nullType)];
      case .namePattern
          when _locals.meaning(pattern) == .none &&
              _tree.leftName(pattern) != .wildcard:
        return _constantSpace(pattern);
      case .variablePattern:
        final type = _tree.nodeAt(_tree.rightPlace(pattern), 1);
        if (type.isNone) return anything;
        return [Space(_exhaustiveness.erased(_reader.read(type)))];
      case .namePattern:
        return anything;
      case .listPattern:
        return [_listSpace(pattern)];
      case .recordPattern:
        return [_recordSpace(pattern)];
      case .objectPattern:
        return [_objectSpace(pattern, body.coerced(pattern))];
      case .constantPattern:
        return _constantSpace(left);
      default:
        // Nobody knows what a relation or a map answers.
        return const [];
    }
  }

  Space _listSpace(Node pattern) {
    final elements = _all(_tree.rightPlace(pattern));
    final type = _types.interface(
      _program.headers.list,
      body.arguments(pattern),
    );
    final rest = elements.indexWhere(
      (element) => _tree.kind(element) == .restPattern,
    );
    final count = elements.length;
    final last = rest < 0 ? 0 : count - rest - 1;
    return Space(
      type,
      restriction: OnlyLength(rest < 0 ? count : count - 1, hasRest: rest >= 0),
      parts: {
        for (final (index, element) in elements.indexed)
          if (index == rest)
            RestKey(rest, last): _tree.leftNode(element).isNone
                ? [Space(type)]
                : _spacesOf(_tree.leftNode(element))
          else if (rest >= 0 && index > rest)
            ElementKey(count - index, isFromEnd: true): _spacesOf(element)
          else
            ElementKey(index, isFromEnd: false): _spacesOf(element),
      },
    );
  }

  Space _recordSpace(Node pattern) {
    final object = _program.headers.objectOrNull;
    final positional = <TypeId>[], named = <NamedType>[];
    final parts = <SpaceKey, List<Space>>{};
    for (final field in _all(_tree.leftPlace(pattern))) {
      if (_tree.kind(field) == .fieldPattern) {
        final name = _fieldName(field);
        named.add(NamedType(name, object));
        parts[MemberKey(name)] = _spacesOf(_tree.rightNode(field));
      } else {
        positional.add(object);
        final name = _names.add('\$${positional.length}');
        parts[MemberKey(name)] = _spacesOf(field);
      }
    }
    return Space(_types.record(positional, named), parts: parts);
  }

  Space _objectSpace(Node pattern, TypeId type) {
    final parts = <SpaceKey, List<Space>>{};
    final inside = _exhaustiveness.erased(type);
    for (final field in _all(_tree.rightPlace(pattern))) {
      final key = MemberKey(
        _fieldName(field),
        of: inside == type ? TypeId.none : type,
      );
      final spaces = _spacesOf(_tree.rightNode(field)), own = parts[key];
      parts[key] = own == null
          ? spaces
          : _exhaustiveness.intersection(own, spaces);
    }
    return Space(inside, parts: parts);
  }

  /// The space with only the value of [constant], or none if that is not one
  /// of a type that has a fixed set of them.
  List<Space> _constantSpace(Node constant) {
    switch (_tree.kind(constant)) {
      case .nullLiteral:
        return const [Space(TypeId.nullType)];
      case .trueLiteral || .falseLiteral:
        final value = _tree.kind(constant) == .trueLiteral;
        return [Space(_bool, restriction: OnlyConstant(value))];
      case .parenthesized || .constant:
        return _constantSpace(_tree.leftNode(constant));
      default:
        break;
    }
    final meaning = body.meaning(constant), id = meaning.declaration;
    if (meaning.kind != .static) return const [];
    switch (_declarations.kind(id)) {
      case .constant:
        return [_enumSpace(id)];
      case .variable:
        return _spaceOf(_program.constants.of(id));
      default:
        return const [];
    }
  }

  Space _enumSpace(DeclarationId value) => Space(
    _program.members.typeOf(value),
    restriction: OnlyConstant(value.index),
  );

  List<Space> _spaceOf(ConstantId value) {
    final constants = _program.constants.constants;
    return switch (constants.kind(value)) {
      .nullValue => const [Space(TypeId.nullType)],
      .falseValue || .trueValue => [
        Space(_bool, restriction: OnlyConstant(value == .trueValue)),
      ],
      .enumValue => [_enumSpace(constants.declarationOf(value))],
      _ => const [],
    };
  }
}

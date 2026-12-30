part of '../inference.dart';

/// An argument of a call.
final class _Argument(
  /// The value, and whether it is a function that is written there.
  final Node value, {
  required final bool isFunction,

  /// The type of its parameter, with type parameters that are still to be
  /// solved, or unknown.
  required final TypeId parameter,
}) {
  TypeId type = TypeId.unknown;
}

/// The parameters of a constructor that it hands on to the one above.
final class const _Forwarded(final int positional, final Set<NameId> named);

extension on Inference {
  TypeId _call(Node node, Node left, TypeId context) {
    final arguments = Arguments(_tree.rightPlace(node));
    if (_namedType(left) case final type?) {
      if (_declarations.kind(type.id) == .extension) {
        _fail(node, 'an applied extension is not a value');
      }
      return _callConstructor(node, type, .unnamed, arguments, context);
    }
    if (_constructorCall(node, left, arguments, context) case final type?) {
      return type;
    }
    if (_extended(left) case final extension?) {
      return _applied(
        node,
        _extensionMember(node, extension, .call, .get),
        _all(arguments.values(_tree)),
        context,
        types: arguments.types(_tree),
        declared: _calledBy(node, left),
      );
    }
    if (context == TypeId.unknown && node != _unused) _requireFinished(left);
    var target = _target(left);
    if (_isUnlikeObject(left, target, arguments)) {
      const member = Member(.dynamicMember, TypeId.dynamicType);
      target = member.type;
      body
        ..setMeaning(left, Meaning.member(member))
        ..setType(left, target);
    }
    if (_isNullTest(node)) return _nullTest(arguments);
    final member = body.meaning(left);
    if (_isRemainder(left, member) && arguments.types(_tree) == .none) {
      return _callNumber(node, left, target, arguments, context);
    }
    return _callValue(node, left, target, arguments, context);
  }

  /// Whether [left] is a method of Object that a dynamic value has, and the
  /// [arguments] do not fit its [type]. Another method can take them.
  /// [Type dynamic](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L22657-L22675)
  bool _isUnlikeObject(Node left, TypeId type, Arguments arguments) {
    if (_tree.kind(left) != .property && _tree.kind(left) != .nullProperty ||
        _types.kind(type) != .function ||
        body.meaning(left).kind != .instance ||
        _types.kind(body.type(_tree.leftNode(left))) != .dynamicType ||
        arguments.types(_tree) != .none) {
      return false;
    }
    final shape = _types.shapeOf(type), values = _all(arguments.values(_tree));
    final named = values.where((a) => _tree.kind(a) == .named).length;
    final positional = values.length - named;
    return named > 0 ||
        positional < shape.required ||
        positional > shape.positionalCount;
  }

  /// Whether [node] calls `identical` with `null` written for an argument. Its
  /// function has been looked at.
  bool _isNullTest(Node node) {
    if (_tree.kind(node) != .call) return false;
    final arguments = Arguments(_tree.rightPlace(node));
    final values = arguments.values(_tree);
    if (_tree.count(values) != 2 || arguments.types(_tree) != .none) {
      return false;
    }
    final first = _tree.itemNode(values, 0), second = _tree.itemNode(values, 1);
    if (!_isNullLiteral(first) && !_isNullLiteral(second)) return false;
    final called = body.meaning(_tree.leftNode(node));
    return called.kind == .static &&
        called.declaration == _program.identity &&
        _tree.kind(first) != .named &&
        _tree.kind(second) != .named;
  }

  /// The type of a call of `identical` with null. That asks the same as `==`,
  /// which compares nothing but the objects if one of them is null, so it tells
  /// the same.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16463-L16467)
  TypeId _nullTest(Arguments arguments) {
    final values = arguments.values(_tree);
    final left = _tree.itemNode(values, 0), right = _tree.itemNode(values, 1);
    final wanted = _program.headers.objectOrNull;
    final own = _inferAs(left, wanted), slot = _slot;
    final other = _inferAs(right, wanted);
    _compare(left, own, slot, right, other, _slot);
    return _bool;
  }

  /// A function whose body still is to tell what it returns can not be called
  /// for a value where nothing else says which type that has.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L374-L386)
  void _requireFinished(Node target) {
    if (_tree.kind(target) != .name) return;
    if (_unfinished.contains(_locals.meaning(target))) {
      _fail(target, 'return type depends on itself');
    }
  }

  /// The function that a call of [left] runs or that of another class below,
  /// if there is one.
  DeclarationId _calledBy(Node node, Node left) {
    final own = body.meaning(node), of = body.meaning(left);
    final meaning = own == Meaning.none ? of : own;
    final isDeclared = switch (meaning.kind) {
      .static || .instance || .extension => meaning.index > 0,
      _ => false,
    };
    if (!isDeclared) return .none;
    final id = meaning.declaration;
    final isFunction =
        _declarations.kind(id) == .function &&
        !_declarations.modifiers(id).has(.getter);
    return isFunction ? id : .none;
  }

  TypeId _callValue(
    Node node,
    Node left,
    TypeId target,
    Arguments arguments,
    TypeId context,
  ) {
    final known = _program.lookup.interfaceOf(target);
    var type = known;
    if (_types.kind(known) != .function) {
      final member = _find(node, target, .call, .get);
      body.setMeaning(node, Meaning.member(member));
      if (member.kind == .field ||
          member.id != .none && !_declarations.isMethod(member.id)) {
        _fail(node, "'call' is not a method");
      }
      type = _program.lookup.interfaceOf(member.type);
    }
    final kind = _types.kind(type);
    if (kind == .function) {
      return _applied(
        node,
        type,
        _all(arguments.values(_tree)),
        context,
        types: arguments.types(_tree),
        declared: _calledBy(node, left),
      );
    }
    final types = arguments.types(_tree);
    if (types != .none) _setArguments(node, _reader.readAll(types));
    for (final argument in _all(arguments.values(_tree))) {
      _use(_valueIn(argument), TypeId.unknown);
    }
    return kind == .never ? TypeId.never : TypeId.dynamicType;
  }

  List<Node> _all(Place list) => [
    for (var i = 0; i < _tree.count(list); i++) _tree.itemNode(list, i),
  ];

  Node _valueIn(Node argument) =>
      _tree.kind(argument) == .named ? _tree.rightNode(argument) : argument;

  // Constructors.

  /// The type of a call of a constructor that is named by its class and its
  /// name, or null if [left] is something else.
  TypeId? _constructorCall(
    Node node,
    Node left,
    Arguments arguments,
    TypeId context,
  ) {
    final named = _constructorOf(left);
    if (named == null) return null;
    if (arguments.types(_tree) != .none) _failGeneric(node);
    return _callConstructor(node, named.$1, named.$2, arguments, context);
  }

  /// The class and the name of the constructor that [node] is, or null if it is
  /// something else.
  (({DeclarationId id, List<TypeId>? arguments}), NameId)? _constructorOf(
    Node node,
  ) {
    final kind = _tree.kind(node);
    final ({DeclarationId id, List<TypeId>? arguments}) type;
    final NameId name;
    if (kind == .shorthand) {
      type = (id: _shorthandClass(node), arguments: null);
      name = _tree.leftName(node);
    } else if (kind == .property) {
      final named = _namedType(_tree.leftNode(node));
      if (named == null || !_hasStatics(named.id)) return null;
      type = named;
      name = _tree.rightName(node);
    } else {
      return null;
    }
    return _staticIn(type.id, name, .get) == .none ? (type, name) : null;
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L324)
  Never _failGeneric(Node node) =>
      _fail(node, 'type arguments go behind the class, not its constructor');

  TypeId _callConstructor(
    Node node,
    ({DeclarationId id, List<TypeId>? arguments}) type,
    NameId name,
    Arguments arguments,
    TypeId context,
  ) {
    final written = arguments.types(_tree);
    final own =
        type.arguments ?? (written == .none ? null : _reader.readAll(written));
    final constructor = _constructorType(node, type.id, name, own);
    _requireInstances(node, type.id);
    if (own != null) _setArguments(node, own);
    final values = _all(arguments.values(_tree));
    return _applied(node, constructor, values, context, declared: type.id);
  }

  TypeId _create(Node node, TypeId context) {
    final constructor = _tree.leftNode(node);
    final arguments = Arguments(_tree.rightPlace(node));
    final type = _tree.kind(constructor) == .shorthand
        ? null
        : _tree.leftNode(constructor);
    if (type == null) {
      return _callConstructor(
        node,
        (id: _shorthandClass(constructor), arguments: null),
        _tree.leftName(constructor),
        arguments,
        context,
      );
    }
    final (named, name) = _constructorName(constructor);
    return _callConstructor(node, named, name, arguments, context);
  }

  /// The class and the name of a constructor behind `new`, `const` or `@`.
  (({DeclarationId id, List<TypeId>? arguments}), NameId) _constructorName(
    Node node,
  ) {
    final type = _tree.leftNode(node), written = _tree.rightPlace(type);
    if (_locals.meaning(type) != .none) _fail(type, 'expected a class');
    final arguments = written == .none ? null : _reader.readAll(written);
    var name = _tree.rightName(node);
    if (name == .none) name = .unnamed;
    if (_tree.kind(type) != .prefixedType) {
      final id = _classIn(type, _meaningOf(type, _tree.leftName(type), .get));
      return ((id: id, arguments: arguments), name);
    }
    final names = _tree.leftPlace(type);
    final first = NameId(_tree.field(names, 0));
    final second = NameId(_tree.field(names, 1));
    final meaning = _meaningOf(type, first, .get);
    if (meaning.kind != .prefix) {
      return ((id: _classIn(type, meaning), arguments: arguments), second);
    }
    final id = _program.scopes.findIn(_file, first, second, at: (_file, type));
    final found = Meaning.of(id == .none ? .none : .static, id.index);
    return ((id: _classIn(type, found), arguments: arguments), name);
  }

  /// The class or alias that [meaning] is, which has to have constructors.
  DeclarationId _classIn(Node node, Meaning meaning) {
    final id = meaning.kind == .static
        ? meaning.declaration
        : DeclarationId.none;
    final owner = id == .none ? id : _classOf(id);
    if (owner == .none || !_declarations.kind(owner).isClass) {
      _fail(node, 'expected a class');
    }
    return id;
  }

  // Arguments.

  /// The type of what a function of [type] returns for the [arguments], where
  /// one of the type [context] is wanted.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.18/horizontal-inference/feature-specification.md#L200-L316)
  TypeId _applied(
    Node node,
    TypeId type,
    List<Node> arguments,
    TypeId context, {
    Place types = Place.none,
    DeclarationId declared = .none,
    _Forwarded? forwarded,
  }) {
    var function = type;
    final count = _types.shapeOf(type).variableCount;
    if (types != .none) {
      final written = _reader.readAll(types);
      if (written.length != count) {
        _fail(node, 'expected $count type arguments');
      }
      _requireBounds(node, type, written);
      _setArguments(node, written);
      function = _types.instantiate(type, written);
    } else if (count > 0) {
      return _appliedGeneric(node, type, arguments, context, declared);
    }
    final shape = _types.shapeOf(function);
    final values = _pairs(node, arguments, shape, forwarded);
    for (final value in values) {
      if (!value.isFunction) _inferArgument(value, value.parameter);
    }
    for (final value in values) {
      if (value.isFunction) _inferArgument(value, value.parameter);
      _coerce(value.value, value.type, value.parameter);
    }
    return shape.result;
  }

  /// Requires that the type [arguments] keep to the bounds of the function
  /// [type].
  void _requireBounds(Node node, TypeId type, List<TypeId> arguments) {
    final shape = _types.shapeOf(type);
    for (final (index, argument) in arguments.indexed) {
      final bound = _types.open(shape.bound(index), arguments);
      if (!_subtypes.isSubtype(argument, bound)) {
        final text = _text(argument);
        _fail(
          node,
          'type argument $text does not match its bound ${_text(bound)}',
        );
      }
    }
  }

  void _inferArgument(_Argument argument, TypeId context) {
    argument.type = _infer(argument.value, context);
  }

  /// The [arguments] with the types of the parameters that they are for.
  List<_Argument> _pairs(
    Node node,
    List<Node> arguments,
    FunctionShape shape, [
    _Forwarded? forwarded,
  ]) {
    var position = forwarded?.positional ?? 0;
    final values = [
      for (final argument in arguments)
        _Argument(
          _valueIn(argument),
          isFunction: _isFunction(argument),
          parameter: _tree.kind(argument) == .named
              ? _namedParameter(argument, shape)
              : position < shape.positionalCount
              ? shape.positional(position++)
              : _fail(argument, 'too many positional arguments'),
        ),
    ];
    if (position < shape.required) {
      final type = _text(shape.positional(position));
      _fail(node, 'missing argument of type $type');
    }
    _requireNamed(node, arguments, shape, {...?forwarded?.named});
    return values;
  }

  /// Requires that the [arguments] all have names of their own that are none of
  /// [names], and that none is missing.
  void _requireNamed(
    Node node,
    List<Node> arguments,
    FunctionShape shape,
    Set<NameId> names,
  ) {
    for (final argument in arguments) {
      if (_tree.kind(argument) == .named &&
          !names.add(_tree.leftName(argument))) {
        _fail(argument, 'duplicate argument');
      }
    }
    for (var i = 0; i < shape.namedCount; i++) {
      final parameter = shape.named(i);
      if (parameter.isRequired && !names.contains(parameter.name)) {
        final text = _names.text(parameter.name);
        _fail(node, "missing argument '$text'");
      }
    }
  }

  TypeId _namedParameter(Node argument, FunctionShape shape) {
    final index = shape.indexOf(_tree.leftName(argument));
    if (index < 0) _fail(argument, 'no parameter with this name');
    return shape.named(index).type;
  }

  bool _isFunction(Node node) => switch (_tree.kind(node)) {
    .function => true,
    .named => _isFunction(_tree.rightNode(node)),
    .parenthesized => _isFunction(_tree.leftNode(node)),
    _ => false,
  };

  TypeId _appliedGeneric(
    Node node,
    TypeId type,
    List<Node> arguments,
    TypeId context,
    DeclarationId declared,
  ) {
    final (first, variables) = _program.opened(type);
    final count = variables.length;
    final shape = _types.shapeOf(_types.instantiate(type, variables));
    final constraints = _constraints(first, count);
    // Anything is dynamic, so that tells nothing.
    if (context != TypeId.unknown && context != TypeId.dynamicType) {
      constraints.match(shape.result, context);
    }
    var solution = constraints.solveInPart(List.filled(count, TypeId.unknown));
    final values = _pairs(node, arguments, shape);
    TypeId inPart(TypeId type) => _types.substitute(type, first, solution);

    final hasStages =
        _tree.version.hasHorizontalInference &&
        values.any((value) => value.isFunction);
    final stages = hasStages ? _stagesOf(values, first, count) : [values];
    for (final (index, stage) in stages.indexed) {
      if (index > 0) solution = constraints.solveInPart(solution);
      for (final areFunctions in const [false, true]) {
        for (final value in stage) {
          if (value.isFunction == areFunctions) {
            _inferArgument(value, inPart(value.parameter));
          }
        }
      }
      for (final value in stage) {
        final call = _callOf(value.type, inPart(value.parameter));
        final own = call == TypeId.none ? value.type : call;
        constraints.match(own, value.parameter);
      }
    }
    solution = _allowed(
      constraints.solve(
        solution,
        isBounded: (index) =>
            declared != .none && _program.headers.isBounded(declared, index),
      ),
    );
    _requireBounds(node, type, solution);
    _setArguments(node, solution);
    for (final value in values) {
      _coerce(value.value, value.type, inPart(value.parameter));
    }
    return inPart(shape.result);
  }

  /// The arguments in the order in which they are looked at. A function whose
  /// parameters have the types that others tell comes behind those.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.18/horizontal-inference/feature-specification.md#L279-L397)
  List<List<_Argument>> _stagesOf(
    List<_Argument> all,
    VariableId first,
    int count,
  ) {
    Set<int> variables(TypeId type) {
      final found = <int>{};
      _types.eachVariable(type, (variable) {
        final index = variable.index - first.index;
        if (index >= 0 && index < count) found.add(index);
      });
      return found;
    }

    final told = [
      for (final value in all)
        variables(_functionIn(value.parameter)?.result ?? value.parameter),
    ];
    final needs = [
      for (final value in all)
        {
          if (value.isFunction)
            for (final type in _untypedIn(value)) ...variables(type),
        },
    ];
    final reach = [
      for (final need in needs)
        {
          for (final (index, own) in told.indexed)
            if (own.any(need.contains)) index,
        },
    ];
    for (final _ in all) {
      for (final own in reach) {
        own.addAll([for (final next in own) ...reach[next]]);
      }
    }
    final stages = <List<_Argument>>[],
        rest = {for (var i = 0; i < all.length; i++) i};
    while (rest.isNotEmpty) {
      final next = [
        for (final index in rest)
          if (reach[index].every(
            (other) => !rest.contains(other) || reach[other].contains(index),
          ))
            index,
      ];
      stages.add([for (final index in next) all[index]]);
      rest.removeAll(next);
    }
    return stages;
  }

  /// The types that the parameters of a function argument get from those of its
  /// parameter.
  Iterable<TypeId> _untypedIn(_Argument argument) sync* {
    final wanted = _functionIn(argument.parameter);
    if (wanted == null) return;
    var node = argument.value;
    while (_tree.kind(node) == .parenthesized) {
      node = _tree.leftNode(node);
    }
    final parts = FunctionParts(_tree.rightPlace(node));
    var position = 0;
    for (final parameter in _all(parts.parameters(_tree))) {
      final own = ParameterParts(_tree.rightPlace(parameter));
      final isNamed = own.modifiers(_tree).has(.named);
      final index = isNamed
          ? wanted.indexOf(_tree.leftName(parameter))
          : position++;
      if (!own.type(_tree).isNone || index < 0) continue;
      if (isNamed) {
        yield wanted.named(index).type;
      } else if (index < wanted.positionalCount) {
        yield wanted.positional(index);
      }
    }
  }

  // Numbers.

  bool _isRemainder(Node node, Meaning member) =>
      const {Kind.property, Kind.nullProperty}.contains(_tree.kind(node)) &&
      member.kind == .instance &&
      (_names.text(_tree.rightName(node)) == 'remainder' ||
          _names.text(_tree.rightName(node)) == 'clamp') &&
      _isNumbers(
        _subtypes.nonNull(body.type(_tree.leftNode(node))),
        member.declaration,
      );

  /// The type of a call of `remainder` or `clamp`.
  TypeId _callNumber(
    Node node,
    Node left,
    TypeId target,
    Arguments arguments,
    TypeId context,
  ) {
    final own = _subtypes.nonNull(body.type(_tree.leftNode(left)));
    final values = _all(arguments.values(_tree));
    final isClamp = values.length == 2;
    TypeId wanted = _operandContext(own, context);
    if (isClamp && wanted == _double) wanted = _num;
    if (isClamp &&
        _isSchemaSubtype(_double, context) &&
        !_isSchemaSubtype(_num, context) &&
        _subtypes.isSubtype(own, _double)) {
      wanted = _double;
    }
    final types = [
      for (final value in values) _coerce(value, _infer(value, wanted), _num),
    ];
    if (!isClamp) return _numberOf(own, types.single);
    for (final type in [_int, _double]) {
      final areAll = [own, ...types].every(
        (other) =>
            !_subtypes.isBottom(other) && _subtypes.isSubtype(other, type),
      );
      if (areAll) return type;
    }
    return _num;
  }
}

part of '../inference.dart';

/// A function that is being looked at.
final class _Function({
  required final Modifiers modifiers,

  /// The type that is wanted of what it returns or yields.
  required final TypeId wanted,

  /// The locals that it reads and that can have another value after it waited,
  /// or nothing for a function that is in no other one.
  final Set<LocalId> suspending = const {},

  /// Whether the type that it returns is that of its declaration.
  final bool isDeclared = true,
}) {
  /// The type of all that it returns or yields.
  TypeId returned = TypeId.never;

  /// Where it returns without a value.
  Node empty = .none;

  /// Whether statements were left out, which could have returned something.
  bool isPartial = false;

  bool get isAsync => modifiers.has(.isAsync);
  bool get isGenerator => modifiers.has(.generator);
}

extension on Inference {
  void _suspend() {
    if (_function.suspending.isNotEmpty) {
      _flow.now = _flow.unsure(_flow.now, _function.suspending);
    }
  }

  /// The type of a function without a name.
  TypeId _closure(Node node, TypeId context) => _functionAt(node, context);

  /// Looks at what runs later than the code around.
  T _later<T>(Node node, T Function(Set<LocalId> suspending) look) {
    final region = _locals.region(node);
    final written = _locals.writtenAround(region);
    final after = _flow.unsure(_flow.now, const {}, written);
    _flow.now = _flow.unsure(after, _locals.written, _locals.captured);
    _flow.forgetCondition();
    final target = _jumps;
    _jumps = null;
    final suspending = _locals.readAround(region).intersection(_locals.written);
    final result = look(suspending);
    _jumps = target;
    _flow.now = after;
    _flow.forgetCondition();
    return result;
  }

  TypeId _functionAt(Node node, TypeId context) {
    final parts = FunctionParts(_tree.rightPlace(node));
    final typeParameters = parts.typeParameters(_tree);
    final count = _tree.count(typeParameters);
    final first = count == 0 ? null : _reader.enter(typeParameters);
    for (final (i, node) in _all(typeParameters).indexed) {
      body.setMeaning(node, Meaning.of(.variable, first!.index + i));
    }
    final wanted = _functionIn(context);
    final shape = wanted == null || wanted.variableCount != count
        ? null
        : count == 0
        ? wanted
        : _types.shapeOf(
            _types.instantiate(wanted.type, [
              for (var i = 0; i < count; i++)
                _types.variable(VariableId(first!.index + i)),
            ]),
          );
    var type = _functionType(node, parts, shape, first);
    if (first != null) {
      type = _types.generalize(type, first, count);
      _reader.leave(count);
    }
    return type;
  }

  TypeId _functionType(
    Node node,
    FunctionParts parts,
    FunctionShape? shape,
    VariableId? first,
  ) {
    final list = parts.parameters(_tree), result = parts.result(_tree);
    _all(list).forEach(_annotationsOf);
    final parameters = _reader.readParameters(
      list,
      (index, parameter) => _parameterType(shape, list, index, parameter),
    );
    final written = result.isNone ? null : _reader.read(result);
    final modifiers = parts.modifiers(_tree);
    TypeId typeWith(TypeId result) => _types.function(
      result,
      positional: parameters.positional,
      required: parameters.required,
      named: parameters.named,
    );
    final local = _locals.meaning(node);
    if (local != .none) {
      // It can call itself.
      _declareFunction(
        local,
        typeWith(written ?? TypeId.dynamicType),
        parts,
        first,
      );
      if (written == null) _unfinished.add(local);
    }
    final returned = _later(node, (suspending) {
      _parameterDefaults(list, parameters.positional, parameters.named);
      return _functionBody(
        parts.body(_tree),
        modifiers,
        written ?? shape?.result ?? TypeId.unknown,
        suspending: suspending,
        isDeclared: written != null,
      );
    });
    final type = typeWith(written ?? returned);
    if (local != .none) {
      _unfinished.remove(local);
      _declareFunction(local, type, parts, first);
    }
    return type;
  }

  void _declareFunction(
    LocalId local,
    TypeId type,
    FunctionParts parts,
    VariableId? first,
  ) {
    final count = _tree.count(parts.typeParameters(_tree));
    final own = first == null ? type : _types.generalize(type, first, count);
    _flow.declare(local, own, isInitialized: true);
  }

  /// The type of a parameter without one, from the type that is wanted.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L274-L284)
  TypeId? _parameterType(
    FunctionShape? shape,
    Place list,
    int index,
    Node parameter,
  ) {
    if (shape == null) return null;
    final own = ParameterParts(_tree.rightPlace(parameter));
    TypeId? wanted;
    if (own.modifiers(_tree).has(.named)) {
      final index = shape.indexOf(_tree.leftName(parameter));
      if (index >= 0) wanted = shape.named(index).type;
    } else if (index < shape.positionalCount) {
      wanted = shape.positional(index);
    }
    if (wanted == null) return null;
    final type = _algebra.closures.greatest(wanted);
    return _subtypes.isSubtype(type, TypeId.nullType)
        ? _program.headers.objectOrNull
        : type;
  }

  /// Requires that a [parameter] without a default value can be null if it can
  /// be left out.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L578-L580)
  void _requireOptional(Node parameter, Modifiers modifiers, TypeId type) {
    final isOptional =
        modifiers.has(Modifiers.named | .optional) &&
        !modifiers.has(Modifiers.isRequired | .isSuper);
    if (isOptional && !_subtypes.isSubtype(TypeId.nullType, type)) {
      _fail(parameter, 'type ${_text(type)} needs a default value');
    }
  }

  /// Declares the parameters in [list], and looks at their default values.
  void _parameterDefaults(
    Place list,
    List<TypeId> positional,
    List<NamedType> named, {
    bool needsDefaults = true,
  }) {
    var position = 0;
    for (final parameter in _all(list)) {
      final parts = ParameterParts(_tree.rightPlace(parameter));
      final modifiers = parts.modifiers(_tree);
      final name = _reader.argumentName(_tree.leftName(parameter), modifiers);
      final type = modifiers.has(.named)
          ? named.firstWhere((other) => other.name == name).type
          : positional[position++];
      final value = parts.byDefault(_tree), local = _locals.meaning(parameter);
      body.setType(parameter, type);
      body.setMeaning(parameter, Meaning.of(.local, local.index));
      if (!value.isNone) {
        _inConstant(() => _inferAs(value, type));
      } else if (needsDefaults) {
        _requireOptional(parameter, modifiers, type);
      }
      if (local != .none) {
        _flow.declare(local, type, isInitialized: true, modifiers: modifiers);
      }
    }
  }

  /// The type that a function with this [node] as its body returns. What is
  /// [wanted] is its written type, or that of the place where it is.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L286-L372)
  TypeId _functionBody(
    Node node,
    Modifiers modifiers,
    TypeId wanted, {
    Set<LocalId> suspending = const {},
    bool isDeclared = true,
  }) {
    final around = _function;
    if (isDeclared) _requireResult(node, modifiers, wanted);
    final function = _Function(
      modifiers: modifiers,
      wanted: _returnContext(modifiers, wanted),
      suspending: suspending,
      isDeclared: isDeclared,
    );
    _function = function;
    var isEnding = false;
    if (_tree.kind(node) == .expressionBody) {
      final type = _infer(_tree.leftNode(node), function.wanted);
      _coerceReturned(_tree.leftNode(node), type, function);
      function.returned = function.isAsync ? _flattened(type) : type;
    } else {
      _statement(node);
      isEnding =
          _tree.kind(node) == .block &&
          !function.isGenerator &&
          !function.isPartial &&
          _flow.isReachable;
      if (function.isPartial) function.returned = TypeId.dynamicType;
      if (isEnding) {
        function.returned = _algebra.bounds.up(
          TypeId.nullType,
          function.returned,
        );
      }
    }
    _function = around;
    final type = _returnedType(function);
    _requireReturns(node, function, isDeclared ? wanted : type, isEnding);
    return type;
  }
}

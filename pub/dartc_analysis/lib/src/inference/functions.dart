part of '../inference.dart';

/// A function that is being looked at.
final class _Function({
  required final Modifiers modifiers,

  /// The type that is wanted of what it returns or yields.
  required final TypeId wanted,

  /// The locals that it reads and that can have another value after it waited,
  /// or nothing for a function that is in no other one.
  final Set<LocalId> suspending = const {},
}) {
  /// The type of all that it returns or yields.
  TypeId returned = TypeId.never;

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
        suspending,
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

  /// Declares the parameters in [list], and looks at their default values.
  void _parameterDefaults(
    Place list,
    List<TypeId> positional,
    List<NamedType> named,
  ) {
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
      if (!value.isNone) _inConstant(() => _inferAs(value, type));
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
    TypeId wanted, [
    Set<LocalId> suspending = const {},
  ]) {
    final around = _function;
    final function = _Function(
      modifiers: modifiers,
      wanted: _returnContext(modifiers, wanted),
      suspending: suspending,
    );
    _function = function;
    if (_tree.kind(node) == .expressionBody) {
      final type = _infer(_tree.leftNode(node), function.wanted);
      _coerceReturned(_tree.leftNode(node), type, function);
      function.returned = function.isAsync ? _flattened(type) : type;
    } else {
      _statement(node);
      if (!function.isGenerator && _flow.isReachable) {
        function.returned = _algebra.bounds.up(
          TypeId.nullType,
          function.returned,
        );
      }
    }
    _function = around;
    return _returnedType(function);
  }

  TypeId _returnContext(Modifiers modifiers, TypeId wanted) {
    if (wanted == TypeId.unknown) return wanted;
    if (modifiers.has(.generator)) {
      final name = modifiers.has(.isAsync) ? 'Stream' : 'Iterable';
      final type = modifiers.has(.isAsync)
          ? _program.asyncClass(name)
          : _program.coreClass(name);
      final base = _baseOf(wanted);
      return _types.kind(base) == .interface && _types.classOf(base) == type
          ? _types.typeAt(base, 0)
          : TypeId.unknown;
    }
    return modifiers.has(.isAsync)
        ? _types.futureOr(_futureValue(wanted))
        : wanted;
  }

  TypeId _futureValue(TypeId type) {
    switch (_types.kind(type)) {
      case .nullable:
        return _futureValue(_types.partOf(type));
      case .futureOr:
        return _types.partOf(type);
      case .interface when _types.classOf(type) == _program.headers.future:
        return _types.typeAt(type, 0);
      case .voidType || .dynamicType || .unknown:
        return type;
      default:
        return _program.headers.objectOrNull;
    }
  }

  TypeId _returnedType(_Function function) {
    final type = function.returned, wanted = function.wanted;
    final greatest = _algebra.closures.greatest(wanted);
    final isVoid =
        greatest == TypeId.voidType ||
        function.isAsync &&
            !function.isGenerator &&
            greatest == _types.futureOr(TypeId.voidType);
    final own = isVoid
        ? TypeId.voidType
        : wanted == TypeId.unknown || _subtypes.isSubtype(type, greatest)
        ? type
        : greatest;
    if (function.isGenerator) {
      final sequence = function.isAsync
          ? _program.asyncClass('Stream')
          : _program.coreClass('Iterable');
      return _types.interface(sequence, [own]);
    }
    return function.isAsync ? _future(_flattened(own)) : own;
  }

  void _coerceReturned(Node node, TypeId type, _Function function) {
    if (function.wanted == TypeId.unknown) return;
    final wanted = _algebra.closures.greatest(function.wanted);
    if (_types.kind(wanted) != .voidType) _coerce(node, type, wanted);
  }

  void _return(Node value) {
    final function = _function;
    if (value.isNone) {
      function.returned = _algebra.bounds.up(
        function.returned,
        TypeId.nullType,
      );
    } else {
      final type = _infer(value, function.wanted);
      _coerceReturned(value, type, function);
      final own = function.isAsync ? _flattened(type) : type;
      function.returned = _algebra.bounds.up(function.returned, own);
    }
    _flow.now = _flow.now.unreachable;
  }

  void _yield(Node value, {required bool isAll}) {
    final function = _function;
    final sequence = function.isAsync
        ? _program.asyncClass('Stream')
        : _program.coreClass('Iterable');
    if (isAll) {
      final type = _infer(value, _types.interface(sequence, [function.wanted]));
      final item = _itemOf(value, type, sequence);
      if (function.wanted != TypeId.unknown) {
        _coerced(value, item, _algebra.closures.greatest(function.wanted));
      }
      function.returned = _algebra.bounds.up(function.returned, item);
    } else {
      final type = _infer(value, function.wanted);
      _coerceReturned(value, type, function);
      function.returned = _algebra.bounds.up(function.returned, type);
    }
    _suspend();
  }
}

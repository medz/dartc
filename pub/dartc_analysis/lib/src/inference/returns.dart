part of '../inference.dart';

extension on Inference {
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
    final own = _isVoid(function)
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
    if (_isVoid(function)) return;
    if (_resultOf(type, function) != TypeId.voidType) {
      _coerce(node, type, wanted);
      return;
    }
    final fits = function.isDeclared
        ? _types.kind(_wantedOf(function)) == .dynamicType
        : _subtypes.isSubtype(type, wanted);
    if (!fits) _fail(node, Inference._noValue);
  }

  /// The type that the value has to have that a function returns, or that the
  /// future is completed with.
  TypeId _wantedOf(_Function function) {
    final wanted = _algebra.closures.greatest(function.wanted);
    return function.isAsync && !function.isGenerator
        ? _types.partOf(wanted)
        : wanted;
  }

  bool _isVoid(_Function function) =>
      _types.kind(_wantedOf(function)) == .voidType;

  /// The type of what a function returns if it returns a value of [type].
  TypeId _resultOf(TypeId type, _Function function) =>
      function.isAsync && !function.isGenerator ? _flattened(type) : type;

  /// Requires that a function with [modifiers] can return what [wanted] says.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2057-L2086)
  void _requireResult(Node node, Modifiers modifiers, TypeId wanted) {
    final isAsync = modifiers.has(.isAsync);
    final isGenerator = modifiers.has(.generator);
    if (wanted == TypeId.voidType) {
      if (isGenerator) _fail(node, 'a generator cannot return void');
      return;
    }
    if (!isAsync && !isGenerator) return;
    final type = !isGenerator
        ? _program.headers.future
        : isAsync
        ? _program.asyncClass('Stream')
        : _program.coreClass('Iterable');
    if (!_subtypes.isSubtype(_types.interface(type, [TypeId.never]), wanted)) {
      _fail(
        node,
        'an async or generator function cannot return ${_text(wanted)}',
      );
    }
  }

  /// Requires that a function that returns a value of [type] does so on all of
  /// its ways. [isEnding] tells if its end can be reached.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19312-L19402)
  void _requireReturns(
    Node node,
    _Function function,
    TypeId type,
    bool isEnding,
  ) {
    if (function.isGenerator) return;
    final value = function.isAsync ? _futureValue(type) : type;
    if (isEnding && !_subtypes.isSubtype(TypeId.nullType, value)) {
      _fail(node, 'missing return of ${_text(value)}');
    }
    if (!function.empty.isNone && !_isEmpty(value)) {
      _fail(function.empty, 'expected a value of type ${_text(value)}');
    }
  }

  /// Whether nothing is to be known of a value of [type].
  bool _isEmpty(TypeId type) => switch (_types.kind(type)) {
    .voidType || .dynamicType || .nullType => true,
    _ => false,
  };

  void _return(Node node) {
    final function = _function, value = _tree.leftNode(node);
    if (value.isNone) {
      if (function.empty.isNone) function.empty = node;
      // It gives no element of what a generator makes.
      if (!function.isGenerator) {
        function.returned = _algebra.bounds.up(
          function.returned,
          TypeId.nullType,
        );
      }
    } else {
      final type = _infer(value, function.wanted);
      _coerceReturned(value, type, function);
      final own = _resultOf(type, function);
      if (function.isDeclared && _isVoid(function) && !_isEmpty(own)) {
        _fail(value, 'cannot return a value here');
      }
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

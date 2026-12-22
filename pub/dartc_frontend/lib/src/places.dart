part of '../dartc_frontend.dart';

/// What an assignment writes, after its receiver and index were evaluated
/// once: a variable, a member or an element. A write takes values of [type]
/// in any kind.
final class _Place(
  final DartType type,
  final _Typed Function() read,
  final void Function(_Typed value) write,
) {
  /// A place that no assignment can reach.
  new readOnly(DartType type, _Typed Function() read)
    : this(type, read, (_) => throw const _OutsideSlice());
}

extension on _Builder {
  /// Every assignment evaluates its place first, then the right operand.
  /// [Assignment](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15850-L16290)
  _Typed _update(
    CompoundAssignmentExpression node,
    Expression target,
    String op, [
    Expression? rhs,
  ]) {
    if (_assignCallback(node) case final value?) return value;
    final place = _placeOf(target, node);
    _Typed assign() {
      final (:result, :checked) = _incoming(rhs!, place.type);
      place.write(checked);
      return result;
    }

    if (op == '=') return assign();
    final old = _refined(place.read(), node.readType!);
    if (op == '??=') {
      final absent = _isNull(old);
      if (absent == null) return old;
      final type = library.typeSystem.promoteToNonNull(node.readType!);
      return _choose(
        absent,
        assign,
        () => _present(old, type),
        _modified(node),
      );
    }
    final right = rhs == null ? _number(1) : _expression(rhs);
    final method = switch (node) {
      AssignmentExpression(:final element) ||
      PrefixExpression(:final element) ||
      PostfixExpression(:final element) => element,
      _ => null,
    };
    final value = _operate(
      method,
      switch (op) {
        '++' => '+',
        '--' => '-',
        _ => op.substring(0, op.length - 1),
      },
      old,
      right,
      type: node.readType,
    );
    place.write(_checked(place.type, value));
    return node is PostfixExpression ? old : value;
  }

  _Place _placeOf(Expression target, CompoundAssignmentExpression node) {
    final setter = node.writeElement;
    if (setter is VariableElement && _bound(_shared(setter))) {
      return _variablePlace(setter);
    }
    if (_nativePlace(target, setter) case final place?) return place;
    if (target is IndexExpression) return _elementPlace(target, node);
    final (source, member) = _selection(target);
    if (setter is SetterElement && _ownerless(setter)) {
      if (!_staticSource(source)) throw const _OutsideSlice();
      return _globalPlace(setter, node.readElement);
    }
    final receiver = _receiver(source), name = member.name;
    if (receiver.kind case _Registration(:final action)) {
      return _registrationPlace(action, name);
    }
    if (setter == null && executable && source?.staticType is DynamicType) {
      return _Place(
        library.typeProvider.dynamicType,
        () => _dynamicField(receiver, name),
        (value) => _dynamicField(receiver, name, value),
      );
    }
    if (setter is! SetterElement) throw const _OutsideSlice();
    return _Place(
      setter.formalParameters.single.type,
      () => _property(receiver, source, name, node.readElement),
      (value) => _isExtension(setter)
          ? _extensionCall(setter, receiver, [
              (name: null, value: value),
            ], source: source)
          : _field(receiver, source, setter, value),
    );
  }

  /// An element of the receiver that [node] indexes, for [assignment] or to
  /// read it.
  _Place _elementPlace(
    IndexExpression node, [
    CompoundAssignmentExpression? assignment,
  ]) {
    final target = _targetOf(node), index = node.index;
    if (target == null || node.isNullAware && target != _tested?.source) {
      throw const _OutsideSlice();
    }
    final receiver = _receiver(target);
    final kind = receiver.kind;
    if (kind is _Instances ||
        _isExtension(assignment?.writeElement ?? node.element) ||
        target.staticType is DynamicType) {
      return _memberPlace(node, target, receiver, assignment);
    }
    if (kind is _ArgumentView) {
      final value = _viewed(kind, receiver, index);
      return .readOnly(index.staticType!, () => value);
    }
    if (kind is _WeakHandle) return _propertyPlace(kind, receiver.word, index);
    if (kind is! _ListOf &&
        kind is! _Memory &&
        kind is! _Bytes &&
        kind != _Value.stringList &&
        kind != _Value.string &&
        kind != _Value.units) {
      throw const _OutsideSlice();
    }
    final types = library.typeProvider;
    final at = _as(_evaluated(index, types.intType), _Value.integer).word;
    return switch (kind) {
      _ListOf() => _Place(
        kind.element,
        () => _readElement(kind, receiver.word, at),
        (value) => _writeElement(kind, receiver.word, at, value),
      ),
      _Memory() => _unitPlace(receiver, at),
      _Bytes() => _bytePlace(kind, receiver, at),
      _Value.stringList => .readOnly(
        types.stringType,
        () => _argumentAt(receiver.word, at),
      ),
      _Value.string => .readOnly(
        types.stringType,
        () => _unitText(receiver.word, at),
      ),
      _Value.units => .readOnly(types.intType, () => _unit(receiver.word, at)),
      _ => throw const _OutsideSlice(),
    };
  }

  /// The element that the operators `[]` and `[]=` give and take.
  _Place _memberPlace(
    IndexExpression node,
    Expression target,
    _Typed receiver,
    CompoundAssignmentExpression? assignment,
  ) {
    final reads = switch (assignment) {
      null => node.element,
      CompoundAssignmentExpression(:final readElement) => readElement,
    };
    final writes = assignment?.writeElement as MethodElement?;
    final key = _expression(node.index), after = _after(target);
    _Typed call(MethodElement? method, String name, List<_Typed> values) {
      if (method != null && _isExtension(method)) {
        final args = [for (final v in values) (name: null, value: v)];
        return _extensionCall(method, receiver, args, source: target);
      }
      return _operatorCall(method, name, receiver, [
        for (final (i, v) in values.indexed)
          method == null ? v : _parameter(method.formalParameters[i].type, v),
      ], after: after);
    }

    return _Place(
      writes?.formalParameters.last.type ?? library.typeProvider.dynamicType,
      () => call(reads as MethodElement?, '[]', [key]),
      (value) => call(writes, '[]=', [key, value]),
    );
  }
}

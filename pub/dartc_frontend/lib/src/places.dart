part of '../dartc_frontend.dart';

/// What an assignment writes, after its receiver and index were evaluated
/// once: a variable, a member or an element. A write takes values of [type]
/// in any kind.
final class _Place(
  final DartType type,
  final _Typed Function() read,
  final void Function(_Typed value) write,
);

extension on _Builder {
  /// Every assignment evaluates its place first, then the right operand.
  /// [Assignment](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15852-L16292)
  _Typed _update(Node node, Node target, [Node? rhs]) {
    final kind = source.kind(node), type = source.type(target);
    final place = _placeOf(target);
    _Typed assign() {
      final (:result, :checked) = _incoming(
        rhs!,
        place.type,
        takesViews: _isPlaceIn(source.written(target)),
      );
      place.write(checked);
      return result;
    }

    if (kind == .assign) return assign();
    final old = _refined(place.read(), type);
    if (kind == .assignIfNull) {
      final absent = _isNull(old);
      if (absent == null) return old;
      final present = model.promoteToNonNull(type);
      return _choose(
        absent,
        assign,
        () => _present(old, present),
        _modified(node),
      );
    }
    final right = rhs == null ? _number(1) : _operand(rhs);
    final value = _operate(
      source.meant(node) as MethodElement?,
      switch (kind) {
        .increment || .incrementAfter => '+',
        .decrement || .decrementAfter => '-',
        _ =>
          _operators[Kind.values[kind.index -
              Kind.assignOr.index +
              Kind.or.index]]!,
      },
      old,
      right,
      type: type,
    );
    place.write(_checked(place.type, value));
    return kind == .incrementAfter || kind == .decrementAfter ? old : value;
  }

  _Place _placeOf(Node node) {
    final setter = source.written(node), getter = source.meant(node);
    if (setter is VariableElement && _locals.containsKey(setter)) {
      return _variablePlace(setter);
    }
    final kind = source.kind(node);
    if (kind == .parenthesized) return _placeOf(source.left(node));
    if (kind == .element || kind == .nullElement) {
      return _elementPlace(node, isWritten: true);
    }
    final (target, name) = _selection(node);
    if (setter is SetterElement && _ownerless(setter)) {
      _checkLoaded(target);
      return _globalPlace(setter, getter);
    }
    final receiver = _receiver(target);
    if (setter == null && target != null && _isDynamic(source.type(target))) {
      return _Place(
        model.dynamicType,
        () => _dynamicField(receiver, name),
        (value) => _dynamicField(receiver, name, value),
      );
    }
    if (setter is! SetterElement) throw const _OutsideSlice();
    return _Place(
      _declaredBy(setter, setter.formalParameters.single.type, target: target),
      () => _property(receiver, target, name, getter),
      (value) => _isExtension(setter)
          ? _extensionCall(setter, receiver, [
              (name: null, value: value),
            ], target: target)
          : _field(receiver, target, setter, value: value),
    );
  }

  /// An element of the receiver that [node] indexes, to read it or, if it
  /// [isWritten], for an assignment.
  _Place _elementPlace(Node node, {bool isWritten = false}) {
    final target = source.left(node), index = source.right(node);
    if (source.kind(node) == .nullElement && target != _tested?.source) {
      throw const _OutsideSlice();
    }
    final reads = source.meant(node) as MethodElement?;
    final writes = isWritten ? source.written(node) as MethodElement? : null;
    final receiver = _receiver(target);
    final kind = receiver.kind;
    if (kind is _Instances ||
        kind is _View ||
        kind == _Value.string ||
        _isExtension(writes ?? reads) ||
        _isDynamic(source.type(target))) {
      return _memberPlace(target, index, receiver, reads, writes);
    }
    if (kind is! _Memory && kind is! _Storage) {
      throw const _OutsideSlice();
    }
    final at = _as(_evaluated(index, model.intType), _Value.integer).word;
    return switch (kind) {
      _Memory() => _unitPlace(receiver, at),
      _Storage() => _slotPlace(kind, receiver.word, at),
      _ => throw const _OutsideSlice(),
    };
  }

  /// The element that the operators `[]` and `[]=` give and take.
  _Place _memberPlace(
    Node target,
    Node index,
    _Typed receiver,
    MethodElement? reads,
    MethodElement? writes,
  ) {
    final key = _operand(index), after = _after(target);
    _Typed call(MethodElement? method, String name, List<_Typed> values) {
      if (method != null && _isExtension(method)) {
        final args = [for (final v in values) (name: null, value: v)];
        return _extensionCall(method, receiver, args, target: target);
      }
      return _operatorCall(
        method,
        name,
        receiver,
        [
          for (final (i, v) in values.indexed)
            method == null
                ? v
                : _parameter(
                    _declaredBy(
                      method,
                      method.formalParameters[i].type,
                      target: target,
                    ),
                    v,
                  ),
        ],
        target: target,
        after: after,
      );
    }

    return _Place(
      writes == null
          ? model.dynamicType
          : _declaredBy(
              writes,
              writes.formalParameters.last.type,
              target: target,
            ),
      () => call(reads, '[]', [key]),
      (value) => call(writes, '[]=', [key, value]),
    );
  }

  /// [Assignment](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15922-L15967)
  /// The expression keeps the right operand's representation, even when
  /// a dynamic check unboxes the value for a setter or variable.
  ///
  /// A place in memory takes what is in a view without an object of it, which
  /// [takesViews] says.
  ({_Typed result, _Typed checked}) _incoming(
    Node rhs,
    DartType type, {
    bool takesViews = false,
  }) {
    final value = takesViews ? _evaluate(rhs) : _expression(rhs);
    _showAs(type, value, rhs);
    return (
      result: value,
      checked: _checked(type, value, own: scope.resolve(_typeOf(rhs))),
    );
  }

  _Typed _evaluated(Node node, DartType type) => _incoming(node, type).checked;
}

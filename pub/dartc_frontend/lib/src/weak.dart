part of '../dartc_frontend.dart';

/// The type argument controls the read type and the covariant write check.
/// The closed program knows the exact handle type before each use.
final class _WeakHandle(final InterfaceType type) implements _Kind {
  bool get expando => type.element.name == 'Expando';
  @override
  String get key => type.getDisplayString();
}

extension on _Builder {
  _WeakHandle _weakKind(DartType? type) {
    if (type is! InterfaceType ||
        _valueType(type) != _Value.weakHandle ||
        objects.declared(type.typeArguments.single) == null) {
      throw const _OutsideSlice();
    }
    return _WeakHandle(type);
  }

  ValueId _createHandle(_WeakHandle handle, ArgumentList list) {
    if (handle.expando) {
      // A literal diagnostic name is unobservable without name or toString.
      if (list.arguments
          case [] || [SimpleStringLiteral() || ast.NullLiteral()]) {
        final owner = _define(NewInstance(sources.expando, 1, storage: .heap));
        _putReference(owner, 0, _define(NullLiteral()));
        return owner;
      }
      throw const _OutsideSlice();
    }
    final arg = list.arguments.single.argumentExpression;
    final kind = _kind(arg);
    if (kind is! _Instances ||
        kind.nullable ||
        !_assignable(handle.type.typeArguments.single, kind)) {
      throw const _OutsideSlice();
    }
    final target = _expression(arg);
    final result = _define(
      NewInstance(sources.weakReference, 1, storage: .heap),
    );
    _putReference(result, 0, target);
    return result;
  }

  void _putReference(ValueId holder, int field, ValueId value) =>
      _define(WriteField(holder, field, value, reference: true));

  ValueId _propertyAt(IndexExpression index, [Expression? rhs]) {
    final target = index.target;
    if (target == null || index.isNullAware) throw const _OutsideSlice();
    final handle = _kind(target), keyKind = _kind(index.index);
    if (handle is! _WeakHandle ||
        !handle.expando ||
        keyKind is! _Instances ||
        keyKind.nullable) {
      throw const _OutsideSlice();
    }
    final owner = _expression(target);
    final key = _expression(index.index);
    // The right operand may itself change the chain before this search.
    final value = rhs == null ? null : _expression(rhs);
    final head = _define(ReadField(owner, 0, reference: true));
    final slot = _define(
      StaticCall(
        findProperty,
        [head, key],
        signature: const CallSignature(
          references: {0, 1},
          returnsReference: true,
        ),
      ),
    );
    final absent = _define(IsNull(slot));
    if (value == null) {
      return _choose(
        absent,
        () => _define(NullLiteral()),
        () => _define(ReadField(slot, propertyEntry.value, reference: true)),
      );
    }

    ValueId remove() => _choose(absent, () => value, () {
      _putReference(slot, propertyEntry.key, value);
      _putReference(slot, propertyEntry.value, value);
      return value;
    });

    ValueId set() {
      final link = _choose(absent, () {
        final link = _define(NewInstance(sources.property, 3, storage: .heap));
        _putReference(link, propertyEntry.next, head);
        _putReference(owner, 0, link);
        return link;
      }, () => slot);
      _putReference(link, propertyEntry.key, key);
      _putReference(link, propertyEntry.value, value);
      return value;
    }

    final kind = _kind(rhs!);
    if (kind == _Value.nullValue) return remove();
    if (kind is! _Instances ||
        !_assignable(handle.type.typeArguments.single, kind.nonNull)) {
      throw const _OutsideSlice();
    }
    return kind.nullable ? _choose(_define(IsNull(value)), remove, set) : set();
  }
}

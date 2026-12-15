part of '../dartc_frontend.dart';

/// The type argument controls the read type and the covariant write check.
/// The closed program knows the exact handle type before each use.
final class _WeakHandle(final InterfaceType type) implements _Kind {
  bool get expando => type.element.name == 'Expando';
  bool get finalizer => type.element.name == 'Finalizer';
  bool get native => type.element.name == 'NativeFinalizer';
  @override
  String get key => type.getDisplayString();
}

extension on _Builder {
  _WeakHandle _weakKind(DartType? type) {
    if (type is! InterfaceType ||
        _valueType(type) != _Value.weakHandle ||
        !_ffi(type, 'NativeFinalizer') &&
            objects.declared(type.typeArguments.single) == null) {
      throw const _OutsideSlice();
    }
    return _WeakHandle(type);
  }

  ValueId _createHandle(_WeakHandle handle, ArgumentList list) {
    if (handle.native) {
      final arg = list.arguments.single.argumentExpression;
      if (_kind(arg) != _Value.nativeCallback) throw const _OutsideSlice();
      final callback = _expression(arg);
      final owner = _define(
        NewInstance(sources.nativeFinalizer, 1, storage: .unlessEscaping),
      );
      _define(WriteField(owner, 0, callback));
      return owner;
    }
    if (handle.finalizer) {
      final arg = list.arguments.single.argumentExpression.unParenthesized;
      final token = handle.type.typeArguments.single;
      if (arg is! SimpleIdentifier || arg.element is! TopLevelFunctionElement) {
        throw const _OutsideSlice();
      }
      final action = arg.element as TopLevelFunctionElement;
      if (!_signature(action, executable) ||
          action.returnType is! VoidType ||
          action.formalParameters.length != 1 ||
          action.formalParameters.single.type != token) {
        throw const _OutsideSlice();
      }
      final callback = _define(
        FunctionReference(request(action, [objects.declared(token)!])),
      );
      final owner = _define(NewInstance(sources.finalizer, 2, storage: .heap));
      _putReference(owner, eventOwner.next, _define(NullLiteral()));
      _define(WriteField(owner, eventOwner.callback, callback));
      return owner;
    }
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

  // Evaluate the receiver and all arguments before reading the chain.
  // A callback becomes eligible through collection, never through attach.
  ValueId _eventCall(MethodInvocation call, Expression target) {
    final handle = _kind(target);
    if (handle is! _WeakHandle || !handle.finalizer && !handle.native) {
      throw const _OutsideSlice();
    }
    final owner = _expression(target);
    final args = call.argumentList.arguments;
    ValueId object(Expression arg) {
      if (_kind(arg) case _Instances(nullable: false)) return _expression(arg);
      throw const _OutsideSlice();
    }

    final watched = object(args.first.argumentExpression);
    if (call.methodName.name == 'detach') {
      return _define(
        StaticCall(handle.native ? settleResources : detachEvents, [
          owner,
          watched,
          if (handle.native) _define(IntLiteral(0)),
        ], signature: const CallSignature(references: {0, 1})),
      );
    }
    if (call.methodName.name != 'attach') throw const _OutsideSlice();
    if (handle.native) return _attachNative(call.argumentList, owner, watched);
    final argument = args[1].argumentExpression;
    final kind = _kind(argument);
    if (kind is! _Instances ||
        !_assignable(handle.type.typeArguments.single, kind)) {
      throw const _OutsideSlice();
    }
    final token = _expression(argument);
    final key = args.elementAtOrNull(2)?.argumentExpression;
    final detach = key == null || key is ast.NullLiteral
        ? _define(NullLiteral())
        : object(key);
    final head = _define(ReadField(owner, eventOwner.next, reference: true));
    final entry = _define(NewInstance(sources.event, 5, storage: .heap));
    _putReference(entry, eventEntry.next, head);
    _putReference(entry, eventEntry.target, watched);
    _putReference(entry, eventEntry.token, token);
    _putReference(entry, eventEntry.detach, detach);
    _putReference(entry, eventEntry.owner, owner);
    _putReference(owner, eventOwner.next, entry);
    return _define(NullLiteral());
  }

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

part of '../dartc_frontend.dart';

/// The type argument controls the read type and the covariant write check.
/// The closed program knows the exact handle type before each use.
final class _WeakHandle(final InterfaceType type) implements _Kind {
  bool get expando => type.element.name == 'Expando';
  bool get finalizer => type.element.name == 'Finalizer';
  bool get native => type.element.name == 'NativeFinalizer';
  bool get reference => type.element.name == 'WeakReference';

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => type.getDisplayString();

  @override
  bool operator ==(Object other) => other is _WeakHandle && other.type == type;

  @override
  int get hashCode => type.hashCode;
}

extension on _Builder {
  _Typed _createHandle(_WeakHandle handle, ArgumentList list) {
    if (handle.finalizer) return _createFinalizer(handle, list);
    if (handle.expando) {
      // A literal diagnostic name is unobservable without name or toString.
      if (list.arguments
          case [] || [SimpleStringLiteral() || ast.NullLiteral()]) {
        // The first link is the Expando itself. All three fields start null.
        return .of(
          handle,
          _define(NewInstance(sources._property, 3, storage: .heap)),
        );
      }
      throw const _OutsideSlice();
    }
    final argument = _expression(list.arguments.single.argumentExpression);
    if (handle.native) {
      if (argument.kind != _Value.nativeCallback) throw const _OutsideSlice();
      final owner = _define(
        NewInstance(sources._nativeFinalizer, 1, storage: .unlessEscaping),
      );
      _define(WriteField(owner, 0, argument.word));
      return .of(handle, owner);
    }
    final target = _tracked(handle, argument);
    final result = _define(
      NewInstance(sources._weakReference, 1, storage: .heap),
    );
    _putReference(result, 0, target);
    return .of(handle, result);
  }

  _Typed _createFinalizer(_WeakHandle handle, ArgumentList list) {
    final arg = list.arguments.single.argumentExpression.unParenthesized;
    final token = handle.type.typeArguments.single;
    if (arg is! SimpleIdentifier || arg.element is! TopLevelFunctionElement) {
      throw const _OutsideSlice();
    }
    final action = arg.element as TopLevelFunctionElement;
    if (!sources._supports(action) ||
        action.returnType is! VoidType ||
        action.formalParameters.length != 1 ||
        action.formalParameters.single.type != token) {
      throw const _OutsideSlice();
    }
    final callback = _define(
      FunctionReference(request(action, [objects.declared(token)!])),
    );
    final owner = _define(NewInstance(sources._finalizer, 2, storage: .heap));
    _putReference(owner, eventOwner.next, _null.word);
    _define(WriteField(owner, eventOwner.callback, callback));
    return .of(handle, owner);
  }

  /// The object that [handle] can follow, which its type argument admits.
  ValueId _tracked(_WeakHandle handle, _Typed value) {
    final kind = value.kind;
    if (kind is! _Instances ||
        kind.nullable ||
        !_assignable(handle.type.typeArguments.single, kind)) {
      throw const _OutsideSlice();
    }
    return value.word;
  }

  void _putReference(ValueId holder, int field, ValueId value) =>
      _define(WriteField(holder, field, value, reference: true));

  _Typed? _handleProperty(_Typed receiver, String name) {
    final handle = receiver.kind as _WeakHandle;
    if (handle.native && name == 'callback') {
      return .of(_Value.nativeCallback, _define(ReadField(receiver.word, 0)));
    }
    if (handle.reference && name == 'target') {
      return .of(
        _referent(handle),
        _define(ReadField(receiver.word, 0, reference: true)),
      );
    }
    return null;
  }

  /// What a read through [handle] gives, or null once it is gone.
  _Instances _referent(_WeakHandle handle) => _Instances(
    objects.declared(handle.type.typeArguments.single)!.classes,
    nullable: true,
  );

  // Evaluate the receiver and all arguments before reading the chain.
  // A callback becomes eligible through collection, never through attach.
  _Typed? _eventCall(
    _WeakHandle handle,
    ValueId owner,
    String name,
    ArgumentList list,
  ) {
    if (!handle.finalizer && !handle.native) return null;
    final args = list.arguments;
    ValueId object(Expression arg) => switch (_expression(arg)) {
      _Typed(kind: _Instances(nullable: false), :final word) => word,
      _ => throw const _OutsideSlice(),
    };
    final watched = object(args.first.argumentExpression);
    if (name == 'detach') {
      _define(
        StaticCall(handle.native ? settleResources : detachEvents, [
          owner,
          watched,
          if (handle.native) _literal(0),
        ], signature: const CallSignature(references: {0, 1})),
      );
      return _null;
    }
    if (name != 'attach') return null;
    if (handle.native) {
      _attachNative(list, owner, watched);
      return _null;
    }
    final token = _expression(args[1].argumentExpression);
    if (token.kind is! _Instances ||
        !_assignable(handle.type.typeArguments.single, token.kind)) {
      throw const _OutsideSlice();
    }
    final key = args.elementAtOrNull(2)?.argumentExpression;
    final detach = key == null || key is ast.NullLiteral
        ? _null.word
        : object(key);
    final head = _define(ReadField(owner, eventOwner.next, reference: true));
    final entry = _define(NewInstance(sources._event, 5, storage: .heap));
    _putReference(entry, eventEntry.next, head);
    _putReference(entry, eventEntry.target, watched);
    _putReference(entry, eventEntry.token, token.word);
    _putReference(entry, eventEntry.detach, detach);
    _putReference(entry, eventEntry.owner, owner);
    _putReference(owner, eventOwner.next, entry);
    return _null;
  }

  /// The value that an Expando keeps for the object [index].
  _Place _propertyPlace(_WeakHandle handle, ValueId owner, Expression index) {
    final key = _expression(index);
    if (!handle.expando ||
        key.kind is! _Instances ||
        (key.kind as _Instances).nullable) {
      throw const _OutsideSlice();
    }
    final kind = _referent(handle);
    return _Place(
      handle.type
          .lookUpMethod('[]=', element.library)!
          .formalParameters
          .last
          .type,
      () => .of(
        kind,
        _define(
          StaticCall(readProperty, [owner, key.word], signature: propertyRead),
        ),
      ),
      // The right operand can change the chain. Search only after evaluation.
      (value) => _define(
        StaticCall(updateProperty, [
          owner,
          key.word,
          _as(value, kind).word,
        ], signature: propertyUpdate),
      ),
    );
  }
}

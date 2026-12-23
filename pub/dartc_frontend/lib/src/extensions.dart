part of '../dartc_frontend.dart';

/// Whether [e] is an instance member of an extension or an extension type.
/// Its static type alone selects it, so a call needs no lookup.
/// [Extension members](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.7/static-extension-methods/feature-specification.md#L341-L385)
/// [Extension types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L1425-L1475)
bool _isExtension(Element? e) =>
    e is ExecutableElement &&
    !e.isStatic &&
    e is! ConstructorElement &&
    (e.enclosingElement is ExtensionElement ||
        e.enclosingElement is ExtensionTypeElement);

/// An extension type has no objects of its own. A value of it is the one that
/// its representation variable names.
extension on _Builder {
  /// Calls [resolved] on [receiver], which [_extensionMember] describes.
  _Typed _extensionCall(
    ExecutableElement resolved,
    _Typed receiver,
    List<_Argument> args, {
    Expression? source,
    DartType? type,
    List<DartType>? types,
  }) {
    final e = resolved.baseElement;
    if (_isForeign(e) && e.name == 'address') _lend(receiver);
    final owner = e.enclosingElement as InstanceElement;
    if (owner is ExtensionTypeElement &&
        e is GetterElement &&
        e.variable == owner.representation) {
      return receiver;
    }
    final target = _extensionMember(
      e,
      source: source,
      type: type,
      types: types,
    );
    final self = _receiverKind(target);
    return _callMember(
      target,
      sources._specializes(self) ? receiver : _as(receiver, self),
      args,
    );
  }

  /// What a method of a class or an extension takes as its receiver.
  _Kind _receiverKind(_Routine method) {
    final owner = method.element.enclosingElement as InstanceElement;
    final type = owner is ExtensionElement
        ? owner.extendedType
        : owner.thisType;
    return sources._declared(method.canonical.resolve(type)) ??
        (throw const _OutsideSlice());
  }

  /// The code of [e], whose receiver has the static type [type], or that of
  /// its [source]. With neither, the receiver is `this`.
  _Routine _extensionMember(
    ExecutableElement e, {
    Expression? source,
    DartType? type,
    List<DartType>? types,
  }) {
    final own = switch (source) {
      ExtensionOverride(:final typeArgumentTypes?) => typeArgumentTypes,
      _ => extensionTypes(
        e,
        type ?? _testedType(source) ?? _enclosingType,
        library,
      ),
    };
    return _Routine(e, [
      for (final t in [...own, ...?types]) scope.resolve(t),
    ]);
  }

  /// The static type of [source], which is not null after a null-aware test.
  DartType? _testedType(Expression? source) => switch (source?.staticType) {
    final type? when source == _tested?.source =>
      library.typeSystem.promoteToNonNull(type),
    final type => type,
  };

  /// The static type of `this`.
  DartType get _enclosingType => switch (_rootOf(element).enclosingElement) {
    ExtensionElement(:final extendedType) => extendedType,
    InstanceElement(:final thisType) => thisType,
    _ => throw const _OutsideSlice(),
  };

  DartType _receiverType(Expression receiver) => switch (receiver) {
    ExtensionOverride(:final argumentList) =>
      argumentList.arguments.single.argumentExpression.staticType!,
    _ => receiver.staticType!,
  };
}

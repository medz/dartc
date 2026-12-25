part of '../dartc_translation.dart';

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
    Node? target,
    DartType? type,
    List<DartType>? types,
  }) {
    final e = resolved;
    if (_isForeign(e) && e.name == 'address') _lend(receiver);
    final owner = e.enclosingElement as InstanceElement;
    if (owner is ExtensionTypeElement &&
        e is GetterElement &&
        e.variable == owner.representation) {
      return receiver;
    }
    final code = _extensionMember(e, target: target, type: type, types: types);
    final self = sources._receiverKind(code)!;
    return _callMember(
      code,
      sources._specializes(self) ? receiver : _as(receiver, self),
      args,
    );
  }

  /// The code of [e], whose receiver has the static type [type], or that of
  /// its [target]. With neither, the receiver is `this`.
  _Routine _extensionMember(
    ExecutableElement e, {
    Node? target,
    DartType? type,
    List<DartType>? types,
  }) {
    final own = target != null && source.isOverride(target)
        ? source.arguments(target)
        : extensionTypes(e, type ?? _testedType(target) ?? _enclosingType);
    return _Routine(e, [
      for (final t in [...own, ...?types]) scope.resolve(t),
    ]);
  }

  /// The static type of [target], which is not null after a null-aware test.
  DartType? _testedType(Node? target) {
    if (target == null) return null;
    final type = _typeOf(target);
    return target == _tested?.source ? model.promoteToNonNull(type) : type;
  }

  /// [type], which [member] declares, as the receiver [target] of the type
  /// [on] has it.
  DartType _declaredBy(
    ExecutableElement member,
    DartType type, {
    Node? target,
    DartType? on,
  }) {
    final owner = member.enclosingElement;
    if (owner is! InstanceElement ||
        owner.typeParameters.isEmpty ||
        !type.isOpen) {
      return type;
    }
    final List<DartType> types;
    if (target != null && source.isOverride(target)) {
      types = source.arguments(target);
    } else {
      final receiver = on ?? _testedType(target) ?? _enclosingType;
      types = _isExtension(member)
          ? extensionTypes(member, receiver)
          : model
                .interfaceOf(receiver)
                .asInstanceOf(owner as InterfaceElement)!
                .typeArguments;
    }
    return substitute(type, owner.typeParameters, types);
  }

  /// The static type of `this`.
  DartType get _enclosingType => switch (_rootOf(element).enclosingElement) {
    ExtensionElement(:final extendedType) => extendedType,
    InstanceElement(:final thisType) => thisType,
    _ => throw const _OutsideSlice(),
  };

  DartType _receiverType(Node receiver) => source.isOverride(receiver)
      ? _typeOf(source.values(receiver).single)
      : _typeOf(receiver);
}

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
  /// The receiver has the static type [type], or that of its [source]. With
  /// neither, it is the one of the member being built.
  _Typed _extensionCall(
    ExecutableElement resolved,
    _Typed receiver,
    List<_Argument> args, {
    Expression? source,
    DartType? type,
    List<DartType>? types,
  }) {
    final e = resolved.baseElement;
    final owner = e.enclosingElement as InstanceElement;
    if (owner is ExtensionTypeElement &&
        e is GetterElement &&
        e.variable == owner.representation) {
      return receiver;
    }
    final own = switch (source) {
      ExtensionOverride(:final typeArgumentTypes?) => typeArgumentTypes,
      _ => switch (type ?? source?.staticType) {
        null => [
          for (final p in owner.typeParameters)
            p.instantiate(nullabilitySuffix: .none),
        ],
        final from => extensionTypes(resolved, from, library),
      },
    };
    final target = _Routine(e, [
      for (final t in [...own, ...?types]) scope.resolve(t),
    ]);
    final self = sources._declared(
      target.resolve(
        owner is ExtensionElement ? owner.extendedType : owner.thisType,
      ),
    );
    if (self == null) throw const _OutsideSlice();
    return _callMember(
      target,
      sources._specializes(self) ? receiver : _as(receiver, self),
      args,
    );
  }

  DartType _receiverType(Expression receiver) => switch (receiver) {
    ExtensionOverride(:final argumentList) =>
      argumentList.arguments.single.argumentExpression.staticType!,
    _ => receiver.staticType!,
  };
}

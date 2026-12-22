part of '../dartc_frontend.dart';

/// A NativeFinalizer, which keeps the address of its callback.
final class _WeakHandle(final InterfaceType type) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => type.getDisplayString();

  @override
  bool operator ==(Object other) => other is _WeakHandle && other.type == type;

  @override
  int get hashCode => type.hashCode;
}

/// The classes of `primitives.dart` whose words the collector clears.
enum _Observer(final String name, final int size) {
  slot('WeakSlot', 1),
  pair('Ephemeron', 2);

  WeakFields get weak => switch (this) {
    slot => .reference(0),
    pair => .property(0, 1),
  };

  static _Observer? of(Element? element) =>
      element == null || !_isPrimitive(element)
      ? null
      : values.where((o) => o.name == element.name).firstOrNull;
}

extension on _Builder {
  _Typed _createHandle(_WeakHandle handle, ArgumentList list) {
    final argument = _expression(list.arguments.single.argumentExpression);
    if (argument.kind != _Value.nativeCallback) throw const _OutsideSlice();
    final owner = _define(
      NewInstance(sources._nativeFinalizer, 1, storage: .unlessEscaping),
    );
    _define(WriteField(owner, 0, argument.word));
    return .of(handle, owner);
  }

  /// A new object that holds [values] until the collector clears them.
  _Typed _observe(_Class cls, List<_Typed> values) {
    final object = _allocate(cls);
    for (final (i, value) in values.indexed) {
      _putReference(object, i, _toGeneral(value).word);
    }
    return .of(cls.kind, object);
  }

  /// A member [target] of an observer, the first of [values].
  _Typed _observing(_Routine target, List<_Typed> values) {
    final object = values.first.word;
    final index = target.element.displayName == 'value' ? 1 : 0;
    if (values.length > 1) {
      _putReference(object, index, _toGeneral(values.last).word);
      return _null;
    }
    final held = _define(ReadField(object, index, reference: true));
    return _as(.of(_Value.managed, held), _declared(target.returnType)!);
  }

  void _putReference(ValueId holder, int field, ValueId value) =>
      _define(WriteField(holder, field, value, reference: true));

  _Typed? _handleProperty(_Typed receiver, String name) => name == 'callback'
      ? .of(_Value.nativeCallback, _define(ReadField(receiver.word, 0)))
      : null;

  _Typed? _handleCall(ValueId owner, String name, ArgumentList list) {
    if (name != 'attach' && name != 'detach') return null;
    final watched = switch (_expression(
      list.arguments.first.argumentExpression,
    )) {
      _Typed(kind: _Instances(nullable: false), :final word) => word,
      _ => throw const _OutsideSlice(),
    };
    if (name == 'attach') {
      _attachNative(list, owner, watched);
    } else {
      _define(
        StaticCall(settleResources, [
          owner,
          watched,
          _literal(0),
        ], signature: const CallSignature(references: {0, 1})),
      );
    }
    return _null;
  }
}

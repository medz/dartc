part of '../dartc_translation.dart';

/// The classes of `primitives.dart` whose words the collector clears. The
/// first [size] of them are no fields of the class.
enum _Observer(final String name, final int size) {
  slot('WeakSlot', 1),
  pair('Ephemeron', 2),
  release('Release', 0);

  WeakFields get weak => switch (this) {
    slot => .reference(0),
    pair => .property(0, 1),
    release => .attachment(target: 0, callback: 1, token: 2, charge: 3),
  };

  static _Observer? of(Element? element) =>
      element == null || !_isPrimitive(element)
      ? null
      : values.where((o) => o.name == element.name).firstOrNull;
}

extension on _Builder {
  /// A new object that holds [values] until the collector clears them.
  _Typed _observe(InterfaceType type, List<_Typed> values) {
    final cls = objects.at(type), object = _allocate(cls, type.typeArguments);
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
    final held = _define(ReadField(object, index, reference: true, weak: true));
    return _as(.of(_Value.managed, held), _declared(target.returnType)!);
  }

  void _putReference(ValueId holder, int field, ValueId value) =>
      _define(WriteField(holder, field, value, reference: true));
}

part of '../dartc_frontend.dart';

/// What a variable holds that can be read before it has a value. A first word
/// of zero says that it has none, where that is no part of a [value].
final class _Late(final _Kind value) implements _Kind {
  late final bool _flagged = switch (value) {
    _Value.string || _Instances(nullable: false) => false,
    _Numbers(none: false) => false,
    _ => true,
  };

  @override
  late final List<Lane> lanes = [if (_flagged) .word, ...value.lanes];

  @override
  String get key => 'late ${value.key}';

  @override
  bool operator ==(Object other) => other is _Late && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// A late variable: where its words are, and what the first read evaluates.
typedef _LateSlot = ({
  VariableElement variable,
  Node? initializer,
  _Typed Function() load,
  void Function(_Typed value) store,
});

/// [Late fields and variables](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1556-L1622)
extension on _Builder {
  _Typed _given(_Late kind, _Typed value) => _Typed(kind, [
    if (kind._flagged) _literal(1),
    ..._as(value, kind.value).lanes,
  ]);

  _Typed _held(_Typed late) {
    final kind = late.kind as _Late;
    return _outOfWords(
      _Typed(kind.value, late.lanes.sublist(kind._flagged ? 1 : 0)),
    );
  }

  /// The value of [slot], which a first read computes and stores. That can
  /// write [variables]. Each read has its own code for that, so what the
  /// initializer declares is not there for the next.
  _Typed _readLate(_LateSlot slot, [List<Element> variables = const []]) {
    final late = slot.load(), given = late.lanes.first;
    final initializer = slot.initializer;
    if (initializer == null) {
      _require(given, .lateInitialization, cold: true);
      return _held(late);
    }
    return _choose(given, () => _held(late), () {
      final kind = late.kind as _Late;
      final outside = _locals.length, retained = _bindings;
      final value = _as(
        _evaluated(initializer, slot.variable.type),
        kind.value,
      );
      _lastUses(retained);
      _retained?.length = retained;
      _locals.keys.skip(outside).toList().forEach(_locals.remove);
      if (slot.variable.isFinal) _unwritten(slot);
      slot.store(_given(kind, value));
      return _outOfWords(value);
    }, variables);
  }

  void _writeLate(_LateSlot slot, _Typed value) {
    if (slot.variable.isFinal) _unwritten(slot);
    slot.store(_given(slot.load().kind as _Late, value));
  }

  /// A final variable takes one value.
  void _unwritten(_LateSlot slot) => _require(
    _define(_isZero(slot.load().lanes.first)),
    .lateInitialization,
    cold: true,
  );

  _LateSlot _localSlot(VariableElement v) => (
    variable: v,
    initializer: closures.plan(declaring).lateInitializers[v],
    load: () => _loadLocal(v),
    store: (value) => _storeLocal(v, value),
  );

  _LateSlot _fieldSlot(_Typed receiver, FieldElement field) {
    final place = routine.place!;
    return (
      variable: field,
      initializer: field.hasInitializer ? field.initializer : null,
      load: () => _readField(receiver.word, place),
      store: (value) => _writeField(receiver.word, place, value),
    );
  }
}

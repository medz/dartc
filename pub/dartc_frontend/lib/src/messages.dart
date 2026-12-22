part of '../dartc_frontend.dart';

const _messageShape = (library: 'dartc:general', name: 'messageShape');

/// What `primitives.dart` has for the messages between isolates.
extension on _Builder {
  _Typed _messagePrimitive(String name, List<_Typed> args) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    _Typed number(Declaration id, List<ValueId> words) =>
        _integer(_define(StaticCall(id, words)));
    _Typed object(Declaration id, List<ValueId> words) => .of(
      _Value.managed,
      _define(
        StaticCall(
          id,
          words,
          signature: const CallSignature(returnsReference: true),
        ),
      ),
    );
    StaticCall given(Declaration id) => StaticCall(id, [
      _toGeneral(args.single).word,
    ], signature: const CallSignature(references: {0}));
    return switch (name) {
      'wordOf' => _integer(_define(given(wordOfReference))),
      'valueOf' => object(referenceOfWord, [word(0)]),
      'isAllocated' => _boolean(_define(StaticCall(inArena, [word(0)]))),
      'objectSize' => number(sizeOfInstance, [word(0)]),
      'edgeCount' => number(numberOfPointers, [word(0), _literal(1)]),
      'edgeOffset' => number(pointerOffset, [word(0), word(1)]),
      'copyObject' => object(copyPayload, [word(0), word(1)]),
      'rememberEdges' => _command(given(rememberStore)),
      'messageShape' => _defer(
        _messageShape,
        [_as(args.single, _Value.integer)],
        _Value.integer,
        (f, tag) => f._shapeOf(tag.single.word),
      ),
      _ => _doublePrimitive(name, args),
    };
  }

  /// A number for each class whose objects a message cannot copy as they are,
  /// and 0 for the others.
  _Typed _shapeOf(ValueId tag) {
    final byShape = <int, List<int>>{};
    for (final (:tag, :shape) in sources._messageShapes) {
      (byShape[shape] ??= []).add(tag);
    }
    for (final MapEntry(key: shape, value: tags) in byShape.entries) {
      _onTag(tag, tags, () => _exit(_integer(_literal(shape))));
    }
    return _integer(_literal(0));
  }
}

extension on LibraryMir {
  List<({int tag, int shape})> get _messageShapes => _ask(
    () => [
      for (final tag in _activationTags.values) (tag: tag, shape: -1),
      for (final c in _objects.created)
        if (_isUnsendable(c.element)) (tag: c.tag, shape: -1),
      for (final MapEntry(key: tag, value: slots) in _borrowed.entries)
        if (slots != 0) (tag: tag, shape: slots),
    ],
  );

  /// Whether [type] or one of its supertypes says so.
  bool _isUnsendable(InterfaceElement type) => _unsendable[type] ??=
      type.metadata.annotations.any((a) {
        if (a.element?.enclosingElement?.name != 'pragma') return false;
        final value = a.computeConstantValue();
        return value?.getField('name')?.toStringValue() ==
            'vm:isolate-unsendable';
      }) ||
      type.allSupertypes.any((t) => _isUnsendable(t.element));
}

/// The first lane of each [Bytes] in a value of [kind] at [slot], as bits. The
/// lane has an address in the object of the third.
int _borrowedLanes(_Kind kind, int slot) => switch (kind) {
  _Memory(type: .bytes) => 1 << slot,
  _Late(:final value, :final _flagged) => _borrowedLanes(
    value,
    _flagged ? slot + 1 : slot,
  ),
  _ => 0,
};

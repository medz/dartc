part of '../dartc_frontend.dart';

const _receivesFromC = Declaration(
  library: 'dartc:general',
  name: 'receivesFromC',
);
const _servesHandles = Declaration(
  library: 'dartc:general',
  name: 'servesHandles',
);
const _isolateOrNone = Declaration(
  library: 'dartc:general',
  name: 'currentIsolate',
);
const _messageShape = Declaration(
  library: 'dartc:general',
  name: 'messageShape',
);
const _constantNumber = Declaration(
  library: 'dartc:general',
  name: 'constantNumber',
);
const _constantAt = Declaration(library: 'dartc:general', name: 'constantAt');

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
      'holdObjects' => number(holdObjects, [word(0)]),
      'objectSize' => number(sizeOfInstance, [word(0)]),
      'objectLayouts' => number(layoutTable, const []),
      'startIsolate' => _startIsolate(word(0)),
      'receivesFromC' => _defer(
        _receivesFromC,
        const [],
        _Value.boolean,
        (f, _) => f._flag(sources._receivesFromC),
      ),
      'servesHandles' => _defer(
        _servesHandles,
        const [],
        _Value.boolean,
        (f, _) => f._flag(sources._servesHandles),
      ),
      'currentIsolate' => _defer(
        _isolateOrNone,
        const [],
        _Value.integer,
        (f, _) => sources._startsIsolates
            ? f._integer(f._define(FunctionReference(currentIsolate)))
            : f._number(0),
      ),
      'endIsolate' => _endIsolate(),
      'endsEarly' => _defer(
        Declaration(library: 'dartc:isolates', name: 'endsEarly'),
        const [],
        _Value.boolean,
        (f, _) => f._flag(sources._startsIsolates || sources._endsLibrary),
      ),
      'interrupts' => _defer(
        Declaration(library: 'dartc:isolates', name: 'interrupts'),
        const [],
        _Value.boolean,
        (f, _) => f._flag(sources._startsIsolates && sources._interrupts),
      ),
      'messageShape' => _defer(
        _messageShape,
        [_as(args.single, _Value.integer)],
        _Value.integer,
        (f, tag) => f._shapeOf(tag.single.word),
      ),
      'constantNumber' => _defer(
        _constantNumber,
        [_toGeneral(args.single)],
        _Value.integer,
        (f, object) => f._numberOf(object.single.word),
      ),
      'constantAt' => _defer(
        _constantAt,
        [_as(args.single, _Value.integer)],
        _Value.managed,
        (f, number) => f._constantNumbered(number.single.word),
      ),
      _ => _doublePrimitive(name, args),
    };
  }

  /// Only this names what the new thread runs.
  _Typed _startIsolate(ValueId mailbox) {
    sources.startsIsolates = true;
    ValueId function(String name) => _define(
      FunctionReference(
        sources._request(objects.ownFunction(name, const []), const [
          _Value.integer,
        ], origin),
      ),
    );
    final started = StaticCall(startIsolate, [
      mailbox,
      function('_runIsolate'),
      function('_abandonIsolate'),
    ]);
    return _boolean(_define(started));
  }

  /// Only a thread that this program started ends here.
  Never _endIsolate() {
    sources.endsIsolates = true;
    _defer(
      Declaration(library: 'dartc:isolates', name: 'end'),
      const [],
      _Value.nullValue,
      (f, _) {
        if (!sources._ask(() => [sources.startsIsolates]).single) {
          f._unreachable();
        }
        f._stop(f._define(StaticCall(endIsolate, const [])));
        throw const _Abrupt();
      },
    );
    _unreachable();
  }

  /// A number for each class whose objects a message cannot copy as they are,
  /// and 0 for the others.
  _Typed _shapeOf(ValueId tag) {
    final byShape = <int, List<int>>{};
    for (final (tag, shape) in sources._messageShapes) {
      (byShape[shape] ??= []).add(tag);
    }
    for (final MapEntry(key: shape, value: tags) in byShape.entries) {
      _onTag(tag, tags, () => _exit(_integer(_literal(shape))));
    }
    return _integer(_literal(0));
  }

  /// The number of a constant that this isolate has made, or -1.
  _Typed _numberOf(ValueId object) {
    for (final (number, (id, _)) in sources._madeConstants.indexed) {
      final made = _define(ReadBinding(_keptWord(id)));
      _onTrue(
        _define(WordEquals(made, object)),
        () => _exit(_integer(_literal(number))),
      );
    }
    return _integer(_literal(-1));
  }

  _Typed _constantNumbered(ValueId number) {
    for (final (i, (id, value)) in sources._madeConstants.indexed) {
      _onTag(number, [i], () {
        _exit(
          _toGeneral(
            value == null
                ? .of(const _Memory(.object), _define(StaticCall(id, const [])))
                : _madeConstant(value),
          ),
        );
      });
    }
    return _toGeneral(_null);
  }
}

extension on LibraryMir {
  /// Whether some code can end another isolate while that runs.
  bool get _interrupts => _ask(() => [_usesInterrupts]).single;

  bool get _usesInterrupts => _known.isEmpty
      ? _instances.containsKey(interruptIsolate)
      : _known.contains('interrupts');

  /// The constants that are made when they are first read. This program tells
  /// the value of only those that it has asked for.
  List<(Declaration, Constant?)> get _madeConstants => _ask(() {
    final now = {
      for (final MapEntry(:key, :value) in _constants.made.entries) value: key,
    };
    return [
      for (final (id, _) in _constants.old) (id, now.remove(id)),
      for (final MapEntry(key: id, :value) in now.entries) (id, value),
    ];
  }, .constants);

  List<(int tag, int shape)> get _messageShapes => _ask(
    () => [for (final MapEntry(:key, :value) in _shapes.entries) (key, value)],
    .shapes,
  );

  Map<int, int> get _shapes {
    final made = {
      for (final value in _constants.made.keys)
        _constantOwner(value, _constantType(value) as InterfaceType).tag,
      for (final MapEntry(:key, :value) in _oldShapes.entries)
        if (value > 0 && value & 1 != 0) key,
    };
    return {
      ..._oldShapes,
      for (final tag in _activationTags.values) tag: -1,
      for (final c in _objects.created)
        if (_isUnsendable(c.element)) c.tag: -1,
      for (final MapEntry(key: tag, value: slots) in _borrowed.entries)
        if (slots != 0 && !made.contains(tag)) tag: slots << 1,
      for (final tag in made)
        tag: (_borrowed[tag] ?? (_oldShapes[tag] ?? 0) >> 1) << 1 | 1,
    };
  }

  /// Whether [type] or one of its supertypes says so.
  bool _isUnsendable(InterfaceElement type) => _unsendable[type] ??=
      _pragma(type.annotations, 'vm:isolate-unsendable') != null ||
      type.allSupertypes.any((t) => _isUnsendable(t.element));
}

/// The first lane of each `Bytes` in a value of [kind] at [slot], as bits. The
/// lane has an address in the object of the third.
int _borrowedLanes(_Kind kind, int slot) => switch (kind) {
  _Memory(type: .bytes) => 1 << slot,
  _Late(:final value, :final _flagged) => _borrowedLanes(
    value,
    _flagged ? slot + 1 : slot,
  ),
  _ => 0,
};

/// The options of the pragma [name] in the [annotations] of something, or null
/// if there is none.
Constant? _pragma(List<Constant> annotations, String name) {
  for (final a in annotations) {
    final type = a.type;
    if (type is! InterfaceType || type.element.name != 'pragma') continue;
    if (a.field('name')?.text == name) return a.field('options');
  }
  return null;
}

part of '../dartc_frontend.dart';

/// Services that a value of any class can need. Each program has its own.
const _equalsGeneral = Declaration(library: 'dartc:general', name: '==');
const _equalsOthers = Declaration(library: 'dartc:general', name: '== others');
const _equalsText = Declaration(library: 'dartc:general', name: '== String');
const _comparesGeneral = Declaration(
  library: 'dartc:general',
  name: 'compares',
);
const _identicalGeneral = Declaration(
  library: 'dartc:general',
  name: 'identical',
);
const _toStringGeneral = Declaration(
  library: 'dartc:general',
  name: 'toString',
);
const _typeTextGeneral = Declaration(
  library: 'dartc:general',
  name: 'typeText',
);
const _instanceGeneral = Declaration(
  library: 'dartc:general',
  name: 'instanceText',
);

/// A name for [tags] that no others have, with the two ends of each range.
String _tagsKey(Iterable<int> tags) {
  if (_dumpPath != null) {
    final names = [for (final t in tags) _tagNames[t] ?? '?$t']..sort();
    final text = names.join('+');
    return names.length <= 3 ? text : '${names.length}#${_digest(text)}';
  }
  final ranges = <(int, int)>[];
  for (final tag in tags.toList()..sort()) {
    if (ranges.lastOrNull case (final first, final last) when tag <= last + 1) {
      ranges.last = (first, tag);
    } else {
      ranges.add((tag, tag));
    }
  }
  return [
    for (final (first, last) in ranges)
      first == last ? '$first' : '$first-$last',
  ].join(',');
}

extension on _Builder {
  /// Names the function [id], which [emit] writes at the end. It takes types
  /// as [demand] tells.
  _Deferred _deferred(
    Declaration id,
    List<_Kind> kinds,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit, [
    _Demand? demand,
  ]) {
    if (!_node.isNone) sources.uses.putIfAbsent(id, () => site!);
    return sources._deferred[id] ??= _Deferred(
      id,
      routine,
      demand ?? _Demand.none,
      sources._sameKinds(kinds),
      result,
      emit,
    );
  }

  /// As [_defer] for a function that depends on [types]. There the type
  /// parameters that they name go by numbers.
  _Typed _deferFor(
    List<DartType> types,
    Declaration Function(List<DartType> types) name,
    List<_Typed> arguments,
    _Kind result,
    _Typed? Function(
      _Builder builder,
      List<_Typed> arguments,
      List<DartType> types,
    )
    emit,
  ) {
    final (:given, :variables, :numbers) = _numbered(types);
    final kinds = [for (final a in arguments) a.kind], id = name(given);
    final call = _deferred(
      id,
      kinds,
      result,
      (f, words) => emit(f, words, given),
      _Demand.of(numbers),
    );
    return _calling(call.id, [
      ...arguments,
      ..._hiddenFor(call, variables),
    ], result);
  }

  ({
    List<DartType> given,
    List<DartType> variables,
    List<TypeParameterElement> numbers,
  })
  _numbered(List<DartType> types) {
    final free = {
      for (final t in types)
        if (t.isOpen) ...t.variables,
    }.toList();
    final numbers = [for (final (i, _) in free.indexed) sources._number(i)];
    return (
      given: free.isEmpty
          ? types
          : [
              for (final t in types)
                substitute(t, free, [for (final n in numbers) n.type]),
            ],
      variables: [for (final v in free) v.type],
      numbers: numbers,
    );
  }

  /// Calls the deferred function [id], which [emit] writes.
  _Typed _defer(
    Declaration id,
    List<_Typed> arguments,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
  ) {
    final call = _deferred(
      id,
      [for (final a in arguments) a.kind],
      result,
      emit,
    );
    return _calling(call.id, arguments, result);
  }

  ValueId _generalCall(Declaration op, List<ValueId> words) {
    final (result, emit) = switch (op) {
      _toStringGeneral => (_Value.string, (_Builder f) => f._toStringBody()),
      _equalsGeneral => (_Value.boolean, (_Builder f) => f._equalsBody()),
      _equalsText => (_Value.boolean, (_Builder f) => f._equalsTextBody()),
      _equalsOthers => (_Value.boolean, (_Builder f) => f._equalsOthersBody()),
      _ => (_Value.boolean, (_Builder f) => f._identicalBody()),
    };
    return _defer(
      op,
      [for (final word in words) .of(_Value.managed, word)],
      result,
      (f, _) {
        emit(f);
        return null;
      },
    ).word;
  }

  /// Nothing has caught the object, so the isolate ends with its text. If
  /// that throws in turn, there is no text. The trace of the throw follows in a
  /// program that records them.
  void _uncaughtBody() {
    final object = _Typed.of(_Value.managed, _current.parameters.first);
    // What gives the text of the object can throw too, and leave its own trace.
    final trace = sources._recordsThrows
        ? _coreCall('_reportedTrace', []).word
        : null;
    final _Paths told = [];
    final (handler, _) = _guarded(const [], () {
      final text = _concatenate([
        _text('Unhandled exception:\n').word,
        _stringOf(object).word,
        _text('\n').word,
      ]);
      if (trace == null) {
        _reported(_printable(text));
      } else {
        told.add((_current, [text.word]));
      }
      return true;
    });
    if (handler.throws.isNotEmpty) {
      _handle(handler);
      final text = _text('Unhandled exception\n').word;
      if (trace == null) return _reported(text);
      told.add((_current, [text]));
    }
    if (trace == null) return;
    // Both ways share what writes the trace.
    final [text] = _joinPaths(const [], told);
    _reported(_printable(_concatenate([text, trace])));
  }

  void _reported(ValueId text) =>
      _end(.of(_Value.nullValue, _define(WriteString(text, error: true))));

  /// Continues in a block taken when [tags] include the [tag] value.
  void _onTag(ValueId tag, Iterable<int> tags, void Function() matched) {
    if (tags.isNotEmpty) _onTrue(_isAmong(tag, tags), matched);
  }

  /// As [_onTag] for any [condition].
  void _onTrue(ValueId condition, void Function() matched) {
    final yes = _block(), no = _block();
    _current.end = Branch(condition, Edge(yes.id), Edge(no.id));
    _current = yes;
    matched();
    _current = no;
  }

  /// Whether [tag] is one of [tags]. One that comes up later can lie between
  /// these, which only builds a deferred function again. So in others [tags]
  /// are small numbers, or all that [tag] can be.
  ValueId _isAmong(ValueId tag, Iterable<int> tags) {
    final own = tags.toList(), all = sources._tags;
    return _isWithin(tag, sources._ask(() => all.ranges(own), .classes));
  }

  /// Whether [tag] is in one of [ranges]. Each comparison halves what is left.
  ValueId _isWithin(ValueId tag, List<(int, int)> ranges) {
    if (ranges case [(final first, final last)]) {
      if (first == last) return _define(WordEquals(tag, _tagNumber(first)));
      final from = _define(IntSubtract(tag, _tagNumber(first)));
      return _define(IntBelow(from, _tagNumber(last + 1, first)));
    }
    if (_outline && sources._asked == null) {
      // Only the end tells which range comes first.
      return [
        for (final range in ranges) _isWithin(tag, [range]),
      ].reduce((a, b) => _define(IntOr(a, b)));
    }
    return _selectByTag(
      [
        (0, 0),
        for (final (first, last) in ranges) ...[(first, 1), (last + 1, 0)],
      ],
      () => tag,
      (isWithin, _, _) => _flag(isWithin != 0),
    ).word;
  }

  /// The classes of the general instances that [admits] takes.
  List<_Class> _covered([bool Function(_Class)? admits]) =>
      sources._coveredBy(admits);

  /// The equality of [c], or null for the one of Object.
  _Member? _ownEquals(_Class c) => _ownMember(c, _message(.method, '=='));

  List<_Class> get _comparing => [
    for (final c in _covered())
      if (_ownEquals(c) != null) c,
  ];

  /// What [c] has for [message], or null for what Object has.
  _Member? _ownMember(_Class c, _Message message) {
    final m = c.member(message);
    return switch (m?.routine.element.enclosingElement) {
      null || ClassElement(isDartCoreObject: true) => null,
      _ => m,
    };
  }

  _Typed _compare(_Routine equals, _Typed receiver, _Typed other) {
    if (!equals.element.body.isNone) {
      _seeAt(equals.element.body, equals.element.source);
    }
    return equals.element.formalParameters.single.isCovariant
        ? _callMember(equals, receiver, [(name: null, value: other)])
        // Both operands are non-null and Object accepts every such value.
        : _staticCall(equals, [receiver, other]);
  }

  /// The function values that compare what they hold.
  List<_Target> get _boundWithEquals {
    final opened = closures.opened;
    return sources._ask(() {
      sources._recall?.equalFunctions();
      return [
        for (final t in opened.values)
          if (t.comparesFields) t,
      ];
    }, .equalFunctions);
  }

  List<(int, Scalar)> get _generalNumbers => [
    if (sources._scalars.contains(Scalar.integer))
      (_tags.integer, Scalar.integer),
    if (sources._scalars.contains(Scalar.floating))
      (_tags.floating, Scalar.floating),
  ];

  _Typed _instanceText(_Typed receiver) => _send(
    receiver,
    _message(.method, 'toString'),
    const [],
    model.stringType,
    held: _Value.string,
  );

  /// What the toString of Object tells of any object. That of a value which
  /// is no object of a class tells no more.
  _Typed _instanceTextOf(_Typed object) =>
      _defer(_instanceGeneral, [_toGeneral(object)], _Value.string, (f, words) {
        final word = words.single.word, classes = f._covered();
        if (classes.isNotEmpty) {
          final isObject = f._matchTags(
            f._presentTags,
            () => f._define(ValueTag(word, f._tags)),
            {for (final c in classes) c.tag},
          );
          f._onTrue(
            isObject.word,
            () => f._exit(f._objectText(.of(_Instances(classes), word))),
          );
        }
        return .of(_Value.string, f._generalCall(_toStringGeneral, [word]));
      });

  void _toStringBody() {
    final word = _current.parameters.first;
    _perFamily(
      word,
      (single) => switch (single.kind) {
        _Instances() => _instanceText(single),
        _Functions() => _functionText(single, _shownTags),
        _ => _stringOf(single),
      },
      record: () => _boxedText(word),
    );
  }

  _Typed _sameText(ValueId a, ValueId b) => _callOwn('_textEquals', const [], [
    .of(_Value.string, a),
    .of(_Value.string, b),
  ]);

  /// Whether [a] and [b] are one word as objects.
  _Typed _isSameWord(_Typed a, _Typed b) =>
      _boolean(_define(WordEquals(_toGeneral(a).word, _toGeneral(b).word)));

  /// Whether the class with the tag [of] has the equality of Object, or false
  /// if the code that tells takes more bytes than it is worth.
  _Typed _comparesByIdentity(_Typed of) =>
      _defer(_comparesGeneral, [of], _Value.boolean, (f, words) {
        final tags = f._tags;
        final others = [
          tags.narrow,
          tags.wide,
          for (final (tag, _) in f._generalNumbers) tag,
          for (final c in f._comparing) c.tag,
          for (final box in sources._madeBoxes) box.tag,
          for (final t in f._boundWithEquals) t.tag,
        ];
        final ranges = sources._ask(() => sources._tags.ranges(others));
        if (ranges.length > 8 * _few) return f._flag(false);
        return f._boolean(
          f._define(f._isZero(f._isWithin(words.single.word, ranges))),
        );
      });

  /// [_equalsBody] where the right operand is known to be a String.
  void _equalsTextBody() {
    final tags = _tags;
    final [a, b, ...] = _current.parameters;
    final tag = _define(ValueTag(a, tags));
    _onTag(tag, [tags.narrow, tags.wide], () => _exit(_sameText(a, b)));
    _exit(_boolean(_generalCall(_equalsGeneral, [a, b])));
  }

  /// [Equality](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16461-L16473)
  void _equalsBody() {
    final tags = _tags;

    final [a, b, ...] = _current.parameters;
    final present = _block();
    final absent = _block();
    _current.end = Branch(a, Edge(present.id), Edge(absent.id));
    _current = absent;
    _exit(_boolean(_define(_isZero(b))));
    _current = present;
    final both = _block(), missing = _block();
    _current.end = Branch(b, Edge(both.id), Edge(missing.id));
    _current = missing;
    _exit(_flag(false));
    _current = both;
    final left = _define(ValueTag(a, tags));
    ValueId right() => _define(ValueTag(b, tags));
    // Most of what is compared here are keys, and most of those are texts.
    final texts = [tags.narrow, tags.wide];
    _onTag(left, texts, () {
      _onTag(right(), texts, () => _exit(_sameText(a, b)));
      _exit(_flag(false));
    });
    for (final (tag, kind) in _generalNumbers) {
      _onTag(left, [tag], () {
        final x = _define(FromGeneral(a, kind)), other = right();
        for (final (tag, k) in _generalNumbers) {
          _onTag(other, [tag], () {
            final y = _define(FromGeneral(b, k));
            final MirOp equals = kind == k
                ? kind == Scalar.integer
                      ? WordEquals(x, y)
                      : DoubleEquals(x, y)
                : kind == Scalar.integer
                ? IntDoubleEquals(x, y)
                : IntDoubleEquals(y, x);
            _exit(_boolean(_define(equals)));
          });
        }
        _exit(_flag(false));
      });
    }
    // One search tells apart the classes with an equality of their own, what
    // compares others, and the rest, which keeps the identity of Object.
    final comparing = _comparing, all = _presentTags.toList()..sort();
    final answers = <int, Object>{
      for (final box in sources._madeBoxes) box.tag: _equalsOthers,
      for (final t in _boundWithEquals) t.tag: _equalsOthers,
      for (final c in comparing) c.tag: _ownEquals(c)!,
    };
    _exit(
      _selectByTag(
        [for (final tag in all) (tag, answers[tag])],
        () => left,
        (answer, from, to) => switch (answer) {
          null => _boolean(_define(WordEquals(a, b))),
          _Member() => _dispatch(
            .of(
              _Instances([
                for (final c in comparing)
                  if (c.tag >= all[from] && c.tag <= all[to - 1]) c,
              ]),
              a,
            ),
            (c) => _ownEquals(c)!,
            (m, self) => _compare(m.routine, self, .of(_Value.managed, b)),
          ),
          _ => _boolean(_generalCall(_equalsOthers, [a, b])),
        },
      ),
    );
  }

  /// [_equalsBody] where the left operand is a record or a function that is
  /// bound to an object. These call others before they end, so all other values
  /// have a function of their own that needs no frame.
  void _equalsOthersBody() {
    final [a, b, ...] = _current.parameters;
    final left = _define(ValueTag(a, _tags));
    _onRecords(a, b, left, isIdentity: false);
    _exit(_boundEquals(a, b, _boundWithEquals));
  }

  /// [Identity](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8569-L8620)
  void _identicalBody() {
    final tags = _tags;
    final [a, b, ...] = _current.parameters;
    _onTrue(_define(WordEquals(a, b)), () => _exit(_flag(true)));
    // Separate boxes for the same integer or binary64 bits are identical. Most
    // values are neither, and those need no tag of the other one.
    final left = _define(ValueTag(a, tags)), numbers = _generalNumbers;
    _onTag(left, [for (final (tag, _) in numbers) tag], () {
      _onTrue(_define(WordEquals(_define(ValueTag(b, tags)), left)), () {
        for (final (tag, kind) in numbers.skip(1)) {
          _onTag(left, [tag], () => _exitIfSame(a, b, kind));
        }
        _exitIfSame(a, b, numbers.first.$2);
      });
      _exit(_flag(false));
    });
    _onRecords(a, b, left, isIdentity: true);
    // What is equal to lanes are the same lanes.
    _onTag(left, [
      for (final c in _covered((c) => c.element.isLanes)) c.tag,
    ], () => _exit(_boolean(_generalCall(_equalsGeneral, [a, b]))));
    _exit(_flag(false));
  }

  /// Leaves with whether [a] and [b] hold the same number of [kind].
  void _exitIfSame(ValueId a, ValueId b, Scalar kind) {
    final x = _define(FromGeneral(a, kind)), y = _define(FromGeneral(b, kind));
    _exit(_boolean(_define(WordEquals(x, y))));
  }

  /// Leaves with whether [a] and [b] are equal, or identical, if [a] is a
  /// record.
  void _onRecords(
    ValueId a,
    ValueId b,
    ValueId left, {
    required bool isIdentity,
  }) {
    final same = isIdentity ? _identical : _equality;
    final boxes = sources._madeBoxes;
    final tags = [for (final box in boxes) box.tag];
    _onTag(left, tags, () {
      if (isIdentity) _rare();
      final right = _define(ValueTag(b, _tags));
      final layouts = boxes._layoutsByTag;
      final shared = boxes._sharesRecords && layouts._hasSeveralLayouts;
      // A map usually asks about keys of the same tag. Only other tags
      // of the same shape can still agree.
      final groups = boxes._byShape;
      if (!isIdentity || !shared) {
        _onTrue(_define(WordEquals(left, right)), () {
          _normal(
            () => _byLayout(
              left,
              layouts,
              (box) => _boolean(
                _sameFields(_fieldsIn(a, box), _fieldsIn(b, box), same),
              ),
            ),
          );
        });
        if (groups.every((g) => g.length == 1)) return _exit(_flag(false));
      }
      if (shared) {
        final name = isIdentity ? '_areSameRecords' : '_areEqualRecords';
        _onTag(
          right,
          tags,
          () => _exit(
            _callOwn(name, const [], [
              .of(_Value.managed, a),
              .of(_Value.managed, b),
            ]),
          ),
        );
        return _exit(_flag(false));
      }
      for (final group in groups) {
        if (group.length == 1) continue;
        final tags = [for (final box in group) box.tag];
        _onTag(left, tags, () {
          _onTag(right, tags, () {
            _exit(
              _inTwoBoxes(
                a,
                b,
                group.first.kind.general,
                isIdentity: isIdentity,
              ),
            );
          });
          _exit(_flag(false));
        });
      }
      _exit(_flag(false));
    });
  }

  /// Whether [a] and [b], records of the shape of [kind] in boxes that differ,
  /// are equal or identical.
  _Typed _inTwoBoxes(
    ValueId a,
    ValueId b,
    _Record kind, {
    required bool isIdentity,
  }) => _defer(
    Declaration(
      library: 'dartc:general',
      name: '${isIdentity ? 'identical' : '=='} ${kind.shape}',
    ),
    [.of(_Value.managed, a), .of(_Value.managed, b)],
    _Value.boolean,
    (f, words) => f._boolean(
      f._sameFields(
        f._unboxed(words.first.word, kind),
        f._unboxed(words.last.word, kind),
        isIdentity ? f._identical : f._equality,
      ),
    ),
  );
}

part of '../dartc_frontend.dart';

/// Services that a value of any class can need. Each program has its own.
const _equalsGeneral = Declaration(library: 'dartc:general', name: '==');
const _equalsText = Declaration(library: 'dartc:general', name: '== String');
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
const _genericFunctionsGeneral = Declaration(
  library: 'dartc:general',
  name: 'hasGenericFunctions',
);
const _instanceGeneral = Declaration(
  library: 'dartc:general',
  name: 'instanceText',
);

/// A name for [tags] that no others have, with the two ends of each range.
String _tagsKey(Iterable<int> tags) {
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
    if (at case final at?) sources.uses.putIfAbsent(id, () => at);
    return sources._deferred[id] ??= _Deferred(
      id,
      routine,
      demand ?? _Demand(const []),
      kinds,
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
      _Demand(numbers),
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
        if (_isOpen(t)) ...variablesOf(t),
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
  /// that throws in turn, there is no text.
  void _uncaughtBody() {
    final object = _Typed.of(_Value.managed, _current.parameters.first);
    final (handler, _) = _guarded(const [], () {
      final text = _concatenate([
        _text('Unhandled exception:\n').word,
        _stringOf(object).word,
        _text('\n').word,
      ]);
      _reported(text.word);
      return true;
    });
    if (handler.throws.isEmpty) return;
    _handle(handler);
    _reported(_text('Unhandled exception\n').word);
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
    final own = tags.toList();
    return _isWithin(
      tag,
      sources._ask(() => sources._tags.ranges(own, objects.unused.contains)),
    );
  }

  /// Comparisons that each halve what is left find one of many [ranges].
  ValueId _isWithin(ValueId tag, List<(int, int)> ranges) {
    if (ranges.length > _few) {
      return _selectByTag(
        [
          (0, false),
          for (final (first, last) in ranges) ...[
            (first, true),
            (last + 1, false),
          ],
        ],
        () => tag,
        (isWithin, _, _) => _flag(isWithin),
      ).word;
    }
    return ranges
        .map((range) {
          final (first, last) = range;
          if (first == last) return _define(WordEquals(tag, _tagNumber(first)));
          final from = _define(IntSubtract(tag, _tagNumber(first)));
          return _define(IntBelow(from, _tagNumber(last + 1, first)));
        })
        .reduce((a, b) => _define(IntOr(a, b)));
  }

  /// The classes of the general instances that [admits] takes.
  List<_Class> _covered([bool Function(_Class)? admits]) => sources._ask(
    () => [
      for (final c in objects.all(sources._generalInstances))
        if (admits?.call(c) ?? true) c,
    ],
  );

  /// The equality of [c], or null for the one of Object.
  _Member? _ownEquals(_Class c) {
    final m = c.member(_message(.method, '=='));
    return switch (m?.routine.element.enclosingElement) {
      null || ClassElement(isDartCoreObject: true) => null,
      _ => m,
    };
  }

  _Typed _compare(_Routine equals, _Typed receiver, _Typed other) {
    at = sources._bodyOf(equals.element);
    return equals.element.formalParameters.single.isCovariant
        ? _callMember(equals, receiver, [(name: null, value: other)])
        // Both operands are non-null and Object accepts every such value.
        : _staticCall(equals, [receiver, other]);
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
    library.typeProvider.stringType,
    held: _Value.string,
  );

  /// What the toString of Object, or of Enum, tells of [receiver].
  _Typed _objectText(_Typed receiver) {
    final kind = receiver.kind;
    if (kind is! _Instances || kind.types.isNotEmpty) {
      throw const _OutsideSlice();
    }
    final tag = _define(ClassTag(receiver.word)), classes = kind.classes;
    _Typed select(bool Function(int tag) admits) => _selectByTag(
      [
        for (final c in classes)
          if (admits(c.tag)) (c.tag, c),
      ],
      () => tag,
      (c, _, _) => _classText(c, receiver),
    );
    final names = [
      for (final c in classes)
        if (_knownName(c) case final name?) (c.tag, name),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final tags = {for (final (tag, _) in names) tag};
    if (!_isSmallerNameTable(names)) {
      return _tellByTag(library.typeProvider.stringType, tag, {
        for (final c in classes)
          c.tag: switch (_knownName(c)) {
            final name? => _address(
              sources._string("Instance of '$name'").symbol,
            ),
            null => null,
          },
      }, (tabled) => select((tag) => !tabled.contains(tag)));
    }
    if (names.length == classes.length) return _namedText(tag, names);
    return _choose(
      _anyOf(tag, {for (final c in classes) c.tag: tags.contains(c.tag)}),
      () => _namedText(tag, names),
      () => select((tag) => !tags.contains(tag)),
    );
  }

  /// The text for an object whose [tag] is among those that have [names].
  _Typed _namedText(ValueId tag, List<(int, String)> names) {
    final table = sources._tableOf(
      ConstantTable(names.map((n) => n.$1), [
        for (final (_, name) in names) sources._string(name).symbol,
      ]),
    );
    final name = _define(SelectedConstant(tag, table));
    return _joined(["Instance of '", _Typed.of(_Value.string, name), "'"]);
  }

  /// Whether a table of [names] by tag, and the code that puts the rest of the
  /// text around one, have fewer bytes than the whole texts.
  bool _isSmallerNameTable(List<(int, String)> names) {
    const rest = 18, code = 150;
    if (names.length <= _few) return false;
    final whole = names.length * rest;
    final first = names.first.$1, last = names.last.$1;
    return sources
        ._ask(() => [sources._tags.count(first, last) + code < whole])
        .single;
  }

  /// The type that every instance of [c] shows, if they have the same.
  String? _knownName(_Class c) {
    final type = _shownOf(c);
    return c.element is EnumElement || _isOpen(type)
        ? null
        : type.getDisplayString();
  }

  _Typed _classText(_Class c, _Typed receiver) {
    if (c.element case final EnumElement e) {
      return _constantName(e, receiver, '${e.name}.');
    }
    return _viewing(
      c,
      receiver.word,
      () => _joined(["Instance of '", ..._typeText(_shownOf(c)), "'"]),
    );
  }

  /// The parts of the text for [type]. Only the arguments of a class that are
  /// not known here need a type at run time.
  List<Object> _typeText(DartType type) => switch (type) {
    _ when !_isOpen(type) => [type.getDisplayString()],
    InterfaceType(:final element, nullabilitySuffix: .none) => [
      '${element.name}<',
      for (final (i, argument) in type.typeArguments.indexed) ...[
        if (i > 0) ', ',
        ..._typeText(argument),
      ],
      '>',
    ],
    _ => [_typeOfWord(_typeWord(type))],
  };

  _Typed _constantName(EnumElement e, _Typed receiver, [String prefix = '']) {
    final index = _define(ReadField(receiver.word, 0));
    final names = [for (final c in e.constants) '$prefix${c.name}'];
    return _tellByTag(
      library.typeProvider.stringType,
      index,
      {
        for (final (i, name) in names.indexed)
          i: _address(sources._string(name).symbol),
      },
      (_) => _selectByTag(
        names.indexed.toList(),
        () => index,
        (name, _, _) => _text(name),
      ),
    );
  }

  /// The name of an enum value of any class.
  _Typed _enumName(_Typed value) {
    final kind = value.kind as _Instances;
    if (kind.nullable) throw const _OutsideSlice();
    if (kind.types.isNotEmpty) {
      return _defer(
        Declaration(library: 'dartc:members', name: '${kind.key}.name'),
        [value],
        _Value.string,
        (f, words) => f._enumName(words.single.as(f.objects.whole(kind))),
      );
    }
    return _selectByTag(
      [for (final c in kind.classes) (c.tag, c.element as EnumElement)],
      () => _define(ClassTag(value.word)),
      (e, _, _) => _constantName(e, value),
    );
  }

  /// What the toString of Object tells of any object.
  _Typed _instanceTextOf(_Typed object) =>
      _defer(_instanceGeneral, [_toGeneral(object)], _Value.string, (f, words) {
        f._perFamily(
          words.single.word,
          (single) => single.kind is _Instances
              ? f._objectText(single)
              : f._stringOf(single),
          byShape: true,
        );
        return null;
      });

  void _toStringBody() => _perFamily(
    _current.parameters.first,
    (single) =>
        single.kind is _Instances ? _instanceText(single) : _stringOf(single),
    byShape: true,
  );

  _Typed _sameText(ValueId a, ValueId b) => _callOwn('_textEquals', const [], [
    .of(_Value.string, a),
    .of(_Value.string, b),
  ]);

  /// [_equalsBody] where the right operand is known to be a String.
  void _equalsTextBody() {
    final tags = _tags;
    final [a, b, ...] = _current.parameters;
    final tag = _define(ValueTag(a, tags));
    _onTag(tag, [tags.narrow, tags.wide], () => _exit(_sameText(a, b)));
    _exit(_boolean(_generalCall(_equalsGeneral, [a, b])));
  }

  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16459-L16471)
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
    final right = _define(ValueTag(b, tags));
    // Most of what is compared here are keys, and most of those are texts.
    final texts = [tags.narrow, tags.wide];
    _onTag(left, texts, () {
      _onTag(right, texts, () => _exit(_sameText(a, b)));
      _exit(_flag(false));
    });
    for (final (tag, kind) in _generalNumbers) {
      _onTag(left, [tag], () {
        final x = _define(FromGeneral(a, kind));
        for (final (other, k) in _generalNumbers) {
          _onTag(right, [other], () {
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
    final comparing = [
      for (final c in _covered())
        if (_ownEquals(c) != null) c,
    ];
    _onTag(left, [for (final c in comparing) c.tag], () {
      _exit(
        _dispatch(
          .of(_Instances(comparing), a),
          (c) => _ownEquals(c)!,
          (m, self) => _compare(m.routine, self, .of(_Value.managed, b)),
        ),
      );
    });
    _onRecords(a, b, left, right, isIdentity: false);
    final bound = sources._ask(
      () => [
        for (final t in closures.opened)
          if (t.comparesBound) t,
      ],
    );
    _onTag(left, [
      for (final t in bound) t.tag,
    ], () => _exit(_boundEquals(a, b, bound)));
    // Booleans and the remaining classes keep Object's identity.
    _exit(_boolean(_define(WordEquals(a, b))));
  }

  /// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8618)
  void _identicalBody() {
    final tags = _tags;

    final [a, b, ...] = _current.parameters;
    final same = _block(), differ = _block();
    _current.end = Branch(
      _define(WordEquals(a, b)),
      Edge(same.id),
      Edge(differ.id),
    );
    _current = same;
    _exit(_flag(true));
    _current = differ;
    // Separate boxes for the same integer or binary64 bits are identical.
    final left = _define(ValueTag(a, tags));
    final right = _define(ValueTag(b, tags));
    for (final (tag, kind) in _generalNumbers) {
      _onTag(left, [tag], () {
        _onTag(
          right,
          [tag],
          () => _exit(
            _boolean(
              _define(
                WordEquals(
                  _define(FromGeneral(a, kind)),
                  _define(FromGeneral(b, kind)),
                ),
              ),
            ),
          ),
        );
        _exit(_flag(false));
      });
    }
    _onRecords(a, b, left, right, isIdentity: true);
    _exit(_flag(false));
  }

  /// Leaves with whether [a] and [b] are equal, or identical, if [a] is a
  /// record.
  void _onRecords(
    ValueId a,
    ValueId b,
    ValueId left,
    ValueId right, {
    required bool isIdentity,
  }) {
    final same = isIdentity ? _identical : _equality;
    final boxes = sources._madeBoxes;
    _onTag(left, [for (final box in boxes) box.tag], () {
      _exit(
        _perBox(
          a,
          boxes,
          (record, box) => _choose(
            _define(WordEquals(right, _tagNumber(box.tag))),
            () => _boolean(_sameFields(record, _fieldsIn(b, box), same)),
            () {
              final others = [
                for (final other in boxes)
                  if (other != box && other.kind.shape == box.kind.shape)
                    other.tag,
              ];
              return others.isEmpty
                  ? _flag(false)
                  : _choose(
                      _isAmong(right, others),
                      () => _inTwoBoxes(
                        a,
                        b,
                        box.kind.general,
                        isIdentity: isIdentity,
                      ),
                      () => _flag(false),
                    );
            },
          ),
        ),
      );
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

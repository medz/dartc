part of '../dartc_frontend.dart';

/// Services that a value of any class can need. Each program has its own.
const _equalsGeneral = (library: 'dartc:general', name: '==');
const _identicalGeneral = (library: 'dartc:general', name: 'identical');
const _toStringGeneral = (library: 'dartc:general', name: 'toString');
const _instanceGeneral = (library: 'dartc:general', name: 'instanceText');

/// The fewest ranges that have all of [tags] and none that is not [free].
List<(int, int)> _ranges(Iterable<int> tags, bool Function(int) free) {
  final result = <(int, int)>[];
  for (final tag in tags.toList()..sort()) {
    if (result.lastOrNull case (final first, final last)
        when [for (var t = last + 1; t < tag; t++) t].every(free)) {
      result.last = (first, tag);
    } else {
      result.add((tag, tag));
    }
  }
  return result;
}

extension on _Builder {
  /// Names the function [id], which [emit] writes at the end.
  void _deferred(
    Declaration id,
    List<_Kind> kinds,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
  ) {
    sources._deferred[id] ??= _Deferred(routine, kinds, result, emit);
    if (at case final at?) sources.uses.putIfAbsent(id, () => at);
  }

  /// Calls the deferred function [id], which [emit] writes.
  _Typed _defer(
    Declaration id,
    List<_Typed> arguments,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
  ) {
    _deferred(id, [for (final a in arguments) a.kind], result, emit);
    return _calling(id, arguments, result);
  }

  ValueId _generalCall(Declaration op, List<ValueId> words) {
    final (result, emit) = switch (op) {
      _toStringGeneral => (_Value.string, (_Builder f) => f._toStringBody()),
      _equalsGeneral => (_Value.boolean, (_Builder f) => f._equalsBody()),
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

  /// Whether [tag] is one of [tags].
  ValueId _isAmong(ValueId tag, Iterable<int> tags) =>
      _isWithin(tag, _ranges(tags, objects.unused.contains));

  ValueId _isWithin(ValueId tag, List<(int, int)> ranges) => ranges
      .map((range) {
        final (first, last) = range;
        if (first == last) return _define(WordEquals(tag, _literal(first)));
        final from = _define(IntSubtract(tag, _literal(first)));
        return _define(IntBelow(from, _literal(last - first + 1)));
      })
      .reduce((a, b) => _define(IntOr(a, b)));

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
    return _selectByTag(
      [for (final c in kind.classes) (c.tag, c)],
      () => _define(ClassTag(receiver.word)),
      (c, _, _) => _classText(c, receiver),
    );
  }

  _Typed _classText(_Class c, _Typed receiver) {
    if (c.element case final EnumElement e) {
      return _constantName(e, receiver, '${e.name}.');
    }
    return _text("Instance of '${c.shown.getDisplayString()}'");
  }

  _Typed _constantName(EnumElement e, _Typed receiver, [String prefix = '']) =>
      _selectByTag(
        e.constants.indexed.toList(),
        () => _define(ReadField(receiver.word, 0)),
        (constant, _, _) => _text('$prefix${constant.name}'),
      );

  /// The name of an enum value of any class.
  _Typed _enumName(_Typed value) {
    final kind = value.kind as _Instances;
    if (kind.nullable) throw const _OutsideSlice();
    if (kind.types.isNotEmpty) {
      return _defer(
        (library: 'dartc:members', name: '${kind.key}.name'),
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
        );
        return null;
      });

  void _toStringBody() => _perFamily(
    _current.parameters.first,
    (single) =>
        single.kind is _Instances ? _instanceText(single) : _stringOf(single),
  );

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
    _onTag(left, [tags.narrow, tags.wide], () {
      _onTag(
        right,
        [tags.narrow, tags.wide],
        () => _exit(
          _callOwn('_textEquals', const [], [
            .of(_Value.string, a),
            .of(_Value.string, b),
          ]),
        ),
      );
      _exit(_flag(false));
    });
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
    _onRecords(a, b, left, right, _equality);
    final bound = sources._ask(
      () => [
        for (final t in closures.opened)
          if (t.comparesBound) t,
      ],
    );
    for (final t in bound) {
      _onTag(left, [t.tag], () => _exit(_boundEquals(a, b, [t])));
    }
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
    _onRecords(a, b, left, right, _identical);
    _exit(_flag(false));
  }

  /// Leaves with whether [a] and [b] are the [same] if [a] is a record.
  void _onRecords(
    ValueId a,
    ValueId b,
    ValueId left,
    ValueId right,
    _Sameness same,
  ) {
    for (final (:kind, :tag) in sources._shapes) {
      _onTag(left, [tag], () {
        _onTag(right, [tag], () {
          final x = _unbox(a, kind), y = _unbox(b, kind);
          _exit(_boolean(_sameFields(x, y, same)));
        });
        _exit(_flag(false));
      });
    }
  }
}

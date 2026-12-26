part of '../dartc_frontend.dart';

/// Tests against a type that a type object tells. It says which tags have it,
/// and only for others the own type of the value matters.
extension on _Builder {
  /// Whether [value], an object or a general word, has the type [wanted]. A
  /// general word takes more to test, so all such tests share a function.
  ValueId _isOfType(_Typed value, _Typed wanted) {
    sources._testsTypes = true;
    return (value.kind == _Value.managed
            ? _defer(
                Declaration(library: 'dartc:types', name: 'any is of a type'),
                [value, wanted],
                _Value.boolean,
                (f, words) => f._isCoveredBy(words.first, words.last),
              )
            : _isCoveredBy(value, wanted))
        .word;
  }

  /// Whether [value], of any kind, has the type [wanted]. The own type of an
  /// object does not tell all, so an object is looked at as such.
  ValueId _isOfAny(_Typed value, _Typed wanted) {
    sources._testsTypes = true;
    return switch (value.kind) {
      _Value.managed || _Instances(nullable: false) => _isOfType(value, wanted),
      _Functions(nullable: false) => _hasOwnType(value, wanted).word,
      final kind when _onlyType(kind) != null => _hasOwnType(
        value,
        wanted,
      ).word,
      _ => _isOfType(_toGeneral(value), wanted),
    };
  }

  _Typed _isCoveredBy(_Typed value, _Typed wanted) => _choose(
    _isCovered(value, wanted),
    () => _flag(true),
    () => _isOther(value, wanted),
  );

  /// Whether [value] has the type [wanted], which mostly covers its tag. Only
  /// another tag needs the own type of [value].
  _Typed _isOther(_Typed value, _Typed wanted) {
    _current.cold = true;
    return _defer(
      Declaration(
        library: 'dartc:types',
        name: '${value.kind.key} has another type',
      ),
      [value, wanted],
      _Value.boolean,
      (f, words) {
        final [value, wanted] = words;
        final kind = value.kind, isAny = kind is! _Instances;
        final classes = isAny ? const <_Class>[] : f.objects.all(kind);
        void exitIf(ValueId covers) =>
            f._onTrue(covers, () => f._exit(f._flag(true)));
        if (isAny || classes.any(f._isTold)) {
          exitIf(f._isCovered(value, wanted, isSecond: true));
          exitIf(f._typeCall('_isInOthers', [wanted, f._tagWord(value)]));
          if (!isAny && classes.every(f._isTold)) return f._flag(false);
        } else if (classes.any((c) => _Tags.isList(c.tag))) {
          exitIf(f._isCovered(value, wanted, isSecond: true));
        }
        if (isAny) {
          f._exitForFutureOr(value, wanted);
          f._exitForRecord(value, wanted);
          f._exitForObject(value, wanted);
        }
        return f._hasOwnType(value, wanted);
      },
    );
  }

  /// Leaves with whether [value] has the type [wanted] if that is a FutureOr.
  /// The own type of a record with an object does not tell.
  void _exitForFutureOr(_Typed value, _Typed wanted) => _onTrue(
    _typeCall('_isFutureOr', [wanted]),
    () => _exit(
      _choose(
        _isOfType(value, _argumentOf(wanted, 0)),
        () => _flag(true),
        () => _hasOwnType(value, wanted),
      ),
    ),
  );

  _Typed _argumentOf(_Typed type, int i) =>
      _callOwn('_argumentAt', const [], [type, _integer(_literal(i))]);

  /// The tag of [value], an object or a general word.
  _Typed _tagWord(_Typed value) => _integer(
    _define(
      value.kind == _Value.managed
          ? ValueTag(value.word, _tags)
          : ClassTag(value.word),
    ),
  );

  /// Whether the tag of [value] is in the first range that [wanted] covers, or
  /// in the second one.
  ValueId _isCovered(_Typed value, _Typed wanted, {bool isSecond = false}) {
    ValueId right(ValueId word, int count) =>
        _define(IntShiftRight(word, _literal(count), signed: false));
    ValueId low(ValueId word, int mask) =>
        _define(IntAnd(word, _literal(mask)));
    final [slot, last, _] = sources._coverage;
    final counts = _define(ReadField(wanted.word, last));
    final (first, count) = isSecond
        ? (right(counts, 44), low(right(counts, 32), sources._mostMore))
        : (_define(ReadField(wanted.word, slot)), low(counts, 0xffffffff));
    final at = _define(IntSubtract(_tagWord(value).word, first));
    return _define(IntBelow(at, count));
  }

  /// Whether the type that [value] has is a subtype of [wanted].
  _Typed _hasOwnType(_Typed value, _Typed wanted) => _boolean(
    _typeCall('_isSubtype', [_runtimeType(value, isShown: false), wanted]),
  );

  /// Leaves with whether [value] has the type [wanted] if it is an object and a
  /// table has the types of all. If both have the same class, this compares the
  /// type arguments that the object holds and makes no type of them.
  void _exitForObject(_Typed value, _Typed wanted) {
    final types = {for (final c in _covered()) c: _testedOf(c)};
    final table = _typeTable(types);
    if (table == null || !types.values.any((t) => t.isOpen)) return;
    final object = value.word;
    final tags = {for (final c in types.keys) c.tag};
    final isObject = _matchTags(
      _presentTags,
      () => _define(ValueTag(object, _tags)),
      tags,
    );
    _onTrue(isObject.word, () {
      final own = _typeAt(table, object), fields = _typeFields(object);
      _exit(_boolean(_typeCall('_isSubtypeWithin', [own, fields, wanted])));
    });
  }

  /// Leaves with whether [value] has the type [wanted] if it is a record. Each
  /// field has to have its own type if that is one of records with this shape.
  void _exitForRecord(_Typed value, _Typed wanted) {
    final boxes = sources._madeBoxes;
    final tag = _define(ValueTag(value.word, _tags));
    _onTag(tag, [for (final box in boxes) box.tag], () {
      if (_sharesRecords) {
        final form = _as(
          _anyForm(value),
          objects.own('_TypeForm', const []).kind,
        );
        return _exit(
          _choose(
            _typeCall('_hasForm', [wanted, form]),
            () => _callOwn('_fieldsHave', const [], [value, wanted]),
            () => _hasOwnType(value, wanted),
          ),
        );
      }
      _exit(
        _perBox(
          value.word,
          boxes,
          (record, box) => _choose(
            _typeCall('_hasForm', [
              wanted,
              _formObject(sources._formOf(box.kind)),
            ]),
            () => _hasFields(record, wanted, 0),
            () => _hasOwnType(value, wanted),
          ),
        ),
      );
    });
  }

  /// Whether the fields of [record] from [first] on have the arguments of
  /// [type].
  _Typed _hasFields(_Typed record, _Typed type, int first) {
    if (first == (record.kind as _Record).fields.length) return _flag(true);
    final own = _argumentOf(type, first);
    final field = _fieldOf(record, first);
    return _choose(
      _isOfAny(field, own),
      () => _hasFields(record, type, first + 1),
      () => _flag(false),
    );
  }
}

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
      final kind when sources._onlyType(kind, false, settled: false) != null =>
        _hasOwnType(value, wanted).word,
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
          exitIf(f._isFutureOrValue(value, wanted));
          final tag = f._tagWord(value).word;
          final boxes = f.sources._madeBoxes;
          f._onTag(tag, [for (final box in boxes) box.tag], () {
            f._exit(f._recordHasType(value, wanted, boxes));
          });
          f._exitForObject(value, wanted);
        }
        return f._hasOwnType(value, wanted);
      },
    );
  }

  /// The value argument of FutureOr can match a record by its fields.
  /// Otherwise the usual test still has to consider a Future.
  ValueId _isFutureOrValue(_Typed value, _Typed wanted) => _choose(
    _typeCall('_isFutureOr', [wanted]),
    () => _boolean(_isOfType(value, _argumentOf(wanted, 0))),
    () => _flag(false),
  ).word;

  _Typed _argumentOf(_Typed type, int i) {
    final arguments = _readOwn(type.as(sources._typeClass.kind), '_arguments');
    return _readSlot(arguments.kind as _Storage, arguments.word, _literal(i));
  }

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

  /// Records have already been tested by shape and fields.
  _Typed _hasOwnType(_Typed value, _Typed wanted) {
    final _Typed type;
    if (value.kind == _Value.managed) {
      sources._typesShown.add(false);
      type = _anyRuntimeType(value, _flag(false));
    } else {
      type = _runtimeType(value, isShown: false);
    }
    return _boolean(_typeCall('_isSubtype', [type, wanted]));
  }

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

  /// Whether the boxed record [value] has the type [wanted]. A field
  /// needs a test only when the type asks for this shape.
  _Typed _recordHasType(_Typed value, _Typed wanted, List<_RecordBox> boxes) {
    final type = wanted.as(sources._typeClass.kind);
    final form = _readOwn(type, '_form').word;
    _Typed other() => sources._needsRecordTypes
        ? _hasOwnType(value, wanted)
        : _callOwn('_otherRecordType', const [], [wanted]);
    if (boxes._sharesRecords) {
      return _choose(
        _define(WordEquals(form, _anyForm(value).word)),
        () => _callOwn('_fieldsHave', const [], [value, wanted]),
        other,
      );
    }
    return _perBox(
      value.word,
      boxes,
      (record, box) => _choose(
        _define(WordEquals(form, _formObject(sources._formOf(box.kind)).word)),
        () => _hasFields(record, wanted, 0),
        other,
      ),
    );
  }

  /// The matching shape says there is one type for every field of [record].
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

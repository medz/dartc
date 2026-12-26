part of '../dartc_frontend.dart';

/// Loops that read a list where it is.
extension on _Builder {
  /// Runs [body] for each [element] of [source], which has no iterator if it is
  /// a list, but an index here.
  bool _walk(
    Node node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) => _walkCounted(node, source, element, (value, _) => body(value, element));

  /// As [_walk], where [body] also gets the number of elements up to the one
  /// that it runs for, if it [counts] them.
  bool _walkCounted(
    Node node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, ValueId count) body, {
    bool counts = false,
  }) {
    final kind = _declared(element) ?? (throw const _OutsideSlice());
    final types = [element], walk = _callOwn('_startWalk', types, [source]);
    final walked = _fieldOf(walk, 0), length = _fieldOf(walk, 1);
    final index = model.freshVariable('index');
    _locals[index] = _integer(_literal(0));
    late _Typed value;
    final returns = _loop(
      node,
      // At the end there is no value, whose fields could be read.
      () => body(_as(value, kind).typed(element), _locals[index]!.word),
      () {
        final place = [walked, length, _locals[index]!];
        final step = _isHeldAlike(element)
            ? _nextHeld(element, place, counts: counts)
            : _callOwn(counts ? '_nextCounted' : '_nextOf', types, place);
        value = _fieldOf(step, 1);
        return _decision((_locals[index] = _fieldOf(step, 0)).word);
      },
      hidden: [index],
    );
    _locals.remove(index);
    return returns;
  }

  /// Runs [body] for each [pair] of an index and an element that [source], of
  /// the class [cls], makes of what it goes through itself.
  bool _walkIndexed(
    Node node,
    _Typed source,
    _Class cls,
    RecordType pair,
    bool Function(_Typed value, DartType type) body,
  ) {
    final kind = _declared(pair) as _Record;
    return _walkCounted(
      node,
      _readField(source.word, _fieldNamed(cls, '_source')),
      pair.fields.last,
      (value, count) {
        final index = _define(IntSubtract(count, _literal(1)));
        final fields = [_integer(index), value];
        return body(
          _record(kind, (i) => _as(fields[i], kind.fields[i])).typed(pair),
          pair,
        );
      },
      counts: true,
    );
  }

  /// Runs [body] for each element of what [source], of the class [cls], goes
  /// through itself. Each must have the type that [source] itself casts to,
  /// which [element] may be wider than.
  bool _walkCast(
    Node node,
    _Typed source,
    _Class cls,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) => _walk(
    node,
    _readField(source.word, _fieldNamed(cls, '_source')),
    model.objectQuestionType,
    (value, own) {
      final cast = sources._typeOf(cls).typeArguments.last;
      final checked = cast.isOpen
          ? _viewing(cls, source.word, () => _checked(cast, value, own: own))
          : _checked(cast, value, own: own);
      final kind = _declared(element) ?? (throw const _OutsideSlice());
      return body(_as(checked, kind).typed(element), element);
    },
  );

  bool _isTypedData(DartType type) =>
      type is InterfaceType &&
      type.asInstanceOf(objects.ownClass('TypedDataList')) != null;

  /// Runs [body] for each [element] of [source], a list whose length cannot
  /// change and whose class alone tells how to read one.
  bool _walkFixed(
    Node node,
    _Typed source,
    DartType element,
    bool Function(_Typed value, DartType type) body,
  ) {
    final intType = model.intType;
    final length = _send(
      source,
      _message(.getter, 'length'),
      const [],
      intType,
    );
    final index = model.freshVariable('index');
    _locals[index] = _integer(_literal(0));
    final returns = _loop(
      node,
      () {
        final at = _locals[index]!;
        final value = _send(source, _message(.method, '[]'), [
          (name: null, value: at),
        ], element);
        _locals[index] = _integer(_define(IntAdd(at.word, _literal(1))));
        return body(value, element);
      },
      () {
        final at = _locals[index]!;
        return _decision(_define(IntLess(at.word, length.word)));
      },
      hidden: [index],
    );
    _locals.remove(index);
    return returns;
  }

  /// What `_nextOf`, or `_nextCounted`, gives for the arguments [place], if every list holds an
  /// [element] the same way. Then the list need not tell how to read one, and
  /// all elements that are held the same way share this function.
  _Typed _nextHeld(
    DartType element,
    List<_Typed> place, {
    required bool counts,
  }) {
    final type = isExact(element) ? element : model.objectQuestionType;
    final list = objects.own('_GrowableList', [element]);
    final slots = _fieldNamed(list, '_slots'), kind = slots.kind as _Storage;
    final result = _Record(2, const [], [_Value.integer, kind.item]);
    final rest = objects.ownFunction('_restOf', [type]);
    final walked = rest.typeOf(rest.element.formalParameters.first);
    return _defer(
      Declaration(
        library: 'dartc:types',
        name: '${counts ? 'counted' : 'next'} of ${kind.key}',
      ),
      [_knownAs(walked, place.first), ...place.skip(1)],
      result,
      (f, words) {
        final [walked, length, index] = words;
        _Typed step(ValueId next, _Typed value) =>
            _Typed(result, [next, ...f._as(value, kind.item).lanes]);
        _Typed isSame() {
          final now = f._readField(walked.word, _fieldNamed(list, '_length'));
          return f._boolean(f._define(WordEquals(now.word, length.word)));
        }

        final isInside = f._define(IntLess(index.word, length.word));
        return f._choose(
          f._choose(isInside, isSame, () => f._flag(false)).word,
          () {
            final storage = f._readField(walked.word, slots).word;
            return step(
              f._define(IntAdd(index.word, f._literal(1))),
              f._readSlot(kind, storage, index.word),
            );
          },
          () {
            // A loop leaves here once. An iterator is the rarer source.
            f._rare();
            final given = f._staticCall(rest, [walked, length]);
            final more = f._fieldOf(given, 0), value = f._fieldOf(given, 1);
            return step(
              counts
                  ? f._callOwn('_countAfter', const [], [index, more]).word
                  : more.word,
              value,
            );
          },
        );
      },
    );
  }

  /// Whether all lists with the static type of elements [type] hold them the
  /// same way. A list of a subtype can hold numbers in its own way, and null
  /// in a record as if it were one.
  bool _isHeldAlike(DartType type) {
    // Whether every value of [t] is an object, which makes one of a record.
    bool isObject(DartType t) =>
        model.isNonNullable(t) &&
        (t is RecordType
            ? t.fields.any(isObject)
            : !isExact(t) && !admitsScalars(t));
    if (!isExact(type)) {
      return isObject(type) || type is! RecordType && !admitsScalars(type);
    }
    return model.isNonNullable(type) &&
        (type is RecordType
            ? type.fields.every(_isHeldAlike)
            : !type.isDartCoreNum);
  }
}

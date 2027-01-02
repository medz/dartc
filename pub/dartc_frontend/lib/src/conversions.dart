part of '../dartc_frontend.dart';

/// Changes of representation. Whoever has a value asks here for the kind that
/// a variable, a parameter or a join needs.
extension on _Builder {
  _Typed _integer(ValueId word) => .of(_Value.integer, word);
  _Typed _boolean(ValueId word) => .of(_Value.boolean, word);
  _Typed _number(int n) => _integer(_literal(n));
  _Typed _flag(bool value) => _boolean(_literal(value ? 1 : 0));
  _Typed get _null => .of(_Value.nullValue, _define(NullLiteral()));

  ValueId _literal(int n) => _define(IntLiteral(n));

  /// The number of the class tag [tag], less that of [from].
  ValueId _tagNumber(int tag, [int from = 0]) => _define(
    (sources.isSeparate ? tag < _Objects.firstTag : _Tags.isNumber(tag))
        ? IntLiteral(tag - from)
        : _TagNumber(tag, from),
  );

  /// Any value of [kind], for a path that never uses it.
  _Typed _zero(_Kind kind) => _Typed(kind, [
    for (final lane in kind.lanes) lane.traced ? _null.word : _literal(0),
  ]);

  GeneralTags get _tags => sources._generalTags;

  /// [value] as [to], where the source type ensures that the conversion
  /// holds. Null converts to a type without null only on a path that the
  /// static types exclude, where any word will do.
  _Typed _as(_Typed value, _Kind to) {
    if (value.kind == to) return value;
    final result = _converted(value, to);
    return _Typed(result.kind, result.lanes, value.type, value.made);
  }

  _Typed _converted(_Typed value, _Kind to) {
    final from = value.kind;
    if (to is _Late) return _given(to, value);
    if (from is _Lanes) return _as(_outOfWords(value), to);
    if (to is _Pointer) {
      return _Typed(to, [_addressIn(value)], value.type);
    }
    if (from is _Pointer) {
      return to == _Value.address
          ? .of(to, _toC(value, from.type, []))
          : _as(_outOfAddress(value), to);
    }
    if (from is _Instances && to is _Instances) return value.as(to);
    if (from == _Value.string && to == _Value.optionalString ||
        from == _Value.optionalString && to == _Value.string) {
      return value.as(to);
    }
    if (to == _Value.address) {
      final type = sources._boundsOf(from as _Instances).first;
      return .of(to, _toC(value, type, []));
    }
    if (from is _Memory && to is _Memory && from.type == to.type) {
      return value.as(to);
    }
    if (from is _Storage && to is _Storage) return _asStorage(value, from, to);
    if (from is _Functions && to is _Functions) {
      return _asFunction(value, from, to);
    }
    if (from == _Value.nullValue && to is! _Numbers) {
      return to.lanes.length == 1 && to.lanes.single.traced ||
              to == _Value.optionalBoolean
          ? value.as(to)
          : _zero(to);
    }
    if (to is _Lanes) return _wordsIn(value.word, to, 0, size: to.lanes.length);
    if (from is _Record && to is _Record) return _asRecord(value, from, to);
    if (to == _Value.managed) return _toGeneral(value);
    if (from == _Value.managed) return _fromGeneral(value.word, to);
    if (from == _Value.boolean && to == _Value.optionalBoolean) {
      sources._generalScalars.add(.boolean);
      return .of(to, _define(ToGeneral(value.word, .boolean)));
    }
    if (from == _Value.optionalBoolean && to == _Value.boolean) {
      return _boolean(_define(FromGeneral(value.word, .boolean)));
    }
    return _asNumber(value, to);
  }

  _Typed _asNumber(_Typed value, _Kind to) {
    final from = _numbers(value.kind);
    if (from == null || _numbers(to) == null) return _excluded(value, to);
    if (to is! _Numbers) return .of(to, value.lanes.last);
    return _Typed(to, switch (value.kind) {
      _Numbers() => value.lanes,
      _Value.integer => [_literal(_Numbers.integerLane), value.word],
      _Value.floating => [_literal(_Numbers.floatingLane), value.word],
      _ => [_literal(_Numbers.nullLane), _literal(0)],
    });
  }

  /// [value] as [to], which has nothing in common with it but null. What a
  /// class or function has for all its type arguments can lead here, but not
  /// with those that the static types tell.
  _Typed _excluded(_Typed value, _Kind to) {
    if (_sharesValues(value.kind, to)) throw const _OutsideSlice();
    return _admitsNull(value.kind) && _admitsNull(to)
        ? _as(_null, to)
        : _unreachable();
  }

  /// [value] as one general word. Every class whose instances become general
  /// joins the classes that the dispatchers cover.
  _Typed _toGeneral(_Typed value) {
    ValueId box(Scalar scalar, int? tag) {
      sources._generalScalars.add(scalar);
      return _define(ToGeneral(value.word, scalar, boxTag: tag));
    }

    switch (value.kind) {
      case _Value.managed ||
          _Value.string ||
          _Value.optionalString ||
          _Value.optionalBoolean ||
          _Value.nullValue:
        return value.as(_Value.managed);
      case final _Functions kind:
        _opened(kind);
        return value.as(_Value.managed);
      case final _Instances kind:
        sources._makeGeneral(kind);
        return value.as(_Value.managed);
      case _Pointer():
        return _toGeneral(_outOfAddress(value));
      case _Value.floating:
        return .of(_Value.managed, box(.floating, _tags.floating));
      case _Value.integer:
        return .of(_Value.managed, box(.integer, _tags.integer));
      case _Value.boolean:
        return .of(_Value.managed, box(.boolean, null));
      case final _Numbers numbers:
        return _perNumber(
          value,
          numbers,
          (single) => _as(single, _Value.managed),
        );
      case final _Record kind when kind.nullable:
        return _choose(
          _define(IsNull(value.lanes.first)),
          () => _null.as(_Value.managed),
          () => _box(_as(value, kind.present)),
        );
      case _Record():
        return _box(value);
      default:
        throw const _OutsideSlice();
    }
  }

  /// Runs [each] with the one scalar or null that [value] is.
  _Typed _perNumber(
    _Typed value,
    _Numbers numbers,
    _Typed Function(_Typed single) each,
  ) {
    final [kind, word] = value.lanes;
    _Typed integer() => each(_integer(word));
    _Typed floating() => each(.of(_Value.floating, word));
    _Typed present() => !numbers.integer
        ? floating()
        : !numbers.floating
        ? integer()
        : _choose(
            _define(WordEquals(kind, _literal(_Numbers.integerLane))),
            integer,
            floating,
          );
    if (!numbers.none) return present();
    return _choose(_define(IsNull(kind)), () => each(_null), present);
  }

  /// The word of a general value already known to have the kind [to].
  _Typed _fromGeneral(ValueId value, _Kind to) {
    switch (to) {
      case _Value.integer:
        return _integer(_define(FromGeneral(value, .integer)));
      case _Value.floating:
        return .of(to, _define(FromGeneral(value, .floating)));
      case _Value.boolean:
        return _boolean(_define(FromGeneral(value, .boolean)));
      case _Value.string ||
          _Value.optionalString ||
          _Value.optionalBoolean ||
          _Value.nullValue ||
          _Functions(isOpen: true) ||
          _Instances():
        return .of(to, value);
      case final _Numbers numbers:
        _Typed number(_Kind kind) => _as(_fromGeneral(value, kind), numbers);
        _Typed present() => switch (numbers.present) {
          final _Value single => number(single),
          _ => _choose(
            _define(
              WordEquals(
                _define(ValueTag(value, _tags)),
                _literal(_tags.integer),
              ),
            ),
            () => number(_Value.integer),
            () => number(_Value.floating),
          ),
        };
        if (!numbers.none) return present();
        return _choose(
          _define(IsNull(value)),
          () => _as(_null, numbers),
          present,
        );
      case final _Record kind when kind.nullable:
        return _choose(
          _define(IsNull(value)),
          () => _as(_null, kind),
          () => _as(_unbox(value, kind.present), kind),
        );
      case final _Record kind:
        return _unbox(value, kind);
      default:
        throw const _OutsideSlice();
    }
  }

  /// A kind that holds every value of [a] and [b], or null if none does.
  _Kind? _joinKinds(_Kind a, _Kind b) {
    if (a == b) return a;
    if (a is _Functions && b is _Functions) {
      return _joinFunctions(a, b);
    }
    if ((_numbers(a), _numbers(b)) case (final x?, final y?)) return x.union(y);
    if (a is _Record && b is _Record && a.shape == b.shape) {
      if (_joinRecords(a, b) case final record?) return record;
    }
    for (final (one, other) in [(a, b), (b, a)]) {
      final optional = one == _Value.nullValue;
      switch (other) {
        case _Memory(:final type)
            when optional || one is _Memory && one.type == type:
          return _Memory(type, nullable: true);
        case _Instances() when optional:
          return other.orNull;
        case _Pointer():
          return _joinKinds(one, objects.declared(other.type)!);
        case _Record() when optional:
          return other.orNull;
        case _Functions() when optional:
          return other.orNull;
        case _Value.boolean || _Value.optionalBoolean
            when optional || one == _Value.boolean:
          return _Value.optionalBoolean;
        case _Value.string || _Value.optionalString
            when optional || one == _Value.string:
          return _Value.optionalString;
        default:
          break;
      }
    }
    if (a is _Instances && b is _Instances) return a.union(b);
    return _representable(a) && _representable(b) ? _Value.managed : null;
  }

  /// Whether [value] is null, or null if its kind excludes that.
  ValueId? _isNull(_Typed value) => switch (value.kind) {
    _Value.nullValue => _literal(1),
    _Instances(nullable: false) || _Numbers(none: false) => null,
    _Pointer() ||
    _Memory(nullable: false) ||
    _Record(nullable: false) ||
    _Functions(nullable: false) => null,
    _Value.managed ||
    _Value.optionalString ||
    _Value.optionalBoolean ||
    _Memory() ||
    _Instances() ||
    _Record() ||
    _Functions() ||
    _Numbers() => _define(IsNull(value.lanes.first)),
    _ => null,
  };

  /// [value], which is no null, if its kind can tell that.
  _Typed _neverNull(_Typed value) =>
      value.kind == _Value.managed ? value : _present(value, model.dynamicType);

  /// [value] on a path where it is not null, of the static type [type].
  _Typed _present(_Typed value, DartType type) => switch (value.kind) {
    final _Instances kind => value.as(kind.nonNull),
    _Numbers(none: true, :final present) => _as(value, present),
    _Memory(:final type) => value.as(_Memory(type)),
    _Record(:final present) => _as(value, present),
    final _Functions kind => value.as(kind.nonNull),
    _Value.optionalString => _as(value, _Value.string),
    _Value.optionalBoolean => _as(value, _Value.boolean),
    _Value.managed || _Value.nullValue => _refined(value, type),
    _ => value,
  };

  /// A read of a variable or field whose static type is [type] here, which a
  /// promotion can narrow. This particular body never reaches an arm where
  /// it has nothing in common with that type.
  _Typed _refined(_Typed value, DartType type) {
    type = scope.resolve(type);
    final result = _narrowedTo(value, type);
    return result.type == null ? result.typed(type) : result;
  }

  _Typed _narrowedTo(_Typed value, DartType type) {
    final kind = value.kind, to = _declared(type);
    // Each kind of argument has a body of its own, and that of a kind which
    // has nothing in common with the type cannot get here.
    if (!_sharesValues(kind, to) || !type.isOpen && !_canHave(kind, type)) {
      return model.isNullable(type) ? _null : _unreachable();
    }
    if (kind is _Instances) {
      final narrowed = _promoted(kind, type);
      if (narrowed.length == 0 && !narrowed.nullable) _unreachable();
      return value.as(narrowed);
    }
    if (kind is _Functions) return value.as(_promotedFunction(kind, type));
    if (kind is _Pointer && to is _Instances && to.areNamed) _unreachable();
    if (kind is _Pointer || to is _Pointer) return value;
    if (to == null || to == _Value.managed) return value;
    final narrows = switch (kind) {
      _Value.managed => true,
      _Value.nullValue => model.isNonNullable(type),
      _Value.optionalBoolean => to == _Value.boolean,
      _Value.optionalString => to == _Value.string,
      _Memory(nullable: true) => to is _Memory && !to.nullable,
      _Record() => to is _Record && to != kind,
      _ => false,
    };
    if (narrows) return _as(value, to);
    if ((kind, _numbers(to)) case (final _Numbers wide, final numbers?)) {
      return _as(value, wide.within(numbers) ?? _unreachable());
    }
    return value;
  }

  /// A source promotion can narrow dispatch, never change a word.
  _Instances _promoted(_Instances original, DartType type) =>
      original.promoted[type] ??= _madePromoted(original, type);

  _Instances _madePromoted(_Instances original, DartType type) {
    final nullable = original.nullable && !model.isNonNullable(type);
    while (type is TypeParameterType) {
      type = type.element.bound;
    }
    if (type is! InterfaceType ||
        type.isDartAsyncFutureOr ||
        objects.declared(type) == null) {
      return nullable ? original : original.nonNull;
    }
    final bound = type.staticShape;
    final within = [
      for (final t in original.types)
        if (hasShapes(t, bound)) t,
    ];
    final exact = _Instances(
      [
        for (final c in original.classes)
          if (hasShape(c.shape, bound)) c,
      ],
      types: within,
      nullable: nullable,
    );
    return within.length == original.types.length
        ? exact
        : exact.union(objects.declared(type)!.nonNull);
  }

  /// If the source did not establish assignability, check it before the
  /// first unboxing, including dynamic arguments and covariant overrides.
  /// An extension type is its representation at run time.
  _Typed _checked(DartType type, _Typed value, {DartType? own}) {
    if (!_needsCheck(type, value, own: own)) return value;
    type = scope.resolve(type);
    final kind = value.kind;
    final test = _hasType(value, type);
    if (_answerOf(test) == false) _fail(.typeError);
    _require(test, .typeError);
    final to = _declared(type);
    if (kind is _Functions && to is _Functions) {
      return _as(value, to).typed(type);
    }
    return _sharesValues(kind, to)
        ? _narrowedTo(value, type).typed(type)
        : _null;
  }

  /// Whether only a test tells that [value] has the [type].
  bool _needsCheck(DartType type, _Typed value, {DartType? own}) {
    type = scope.resolve(type);
    own = value.type ?? own;
    return (own == null || !model.isSubtypeOf(scope.resolve(own), type)) &&
        !_proves(value, type);
  }

  /// The value of [node], one of those that the expression [whole] can have.
  _Typed _arm(Node node, Node whole) {
    final value = _expression(node);
    _showAs(_typeOf(whole), value, node);
    return value;
  }

  /// Notes that a program has [value], which [node] gives, as an object of any
  /// [type], if that is a function or has some. The libraries keep others as
  /// objects, but do not show them.
  void _showAs(DartType type, _Typed value, [Node node = .none]) {
    type = scope.resolve(type);
    if (type is! DynamicType && !type.isDartCoreObject) return;
    _showParts(value, node);
    if (value.kind case final _Functions kind) _show(kind);
  }

  /// Notes that a program shows the functions which [value] has as elements or
  /// fields, as far as its type tells.
  void _showParts(_Typed value, Node node) {
    if (value.kind is _Functions) return;
    final type = node.isNone ? value.type : scope.resolve(_typeOf(node));
    if (type != null) _showIn(type);
  }

  void _showIn(DartType type) {
    if (sources._declared(type) case final _Functions kind) return _show(kind);
    if (type is InterfaceType) type.typeArguments.forEach(_showIn);
    if (type is RecordType) {
      for (final field in [...type.positionalFields, ...type.namedFields]) {
        _showIn(field.type);
      }
    }
  }

  void _show(_Functions kind) {
    if (!sources.libraries.standard.contains(routine.element.library)) {
      closures.shows.add(kind);
    }
  }

  /// What [test], which was just made, always gives, or null if that depends.
  bool? _answerOf(ValueId test) => switch (_constantOf(test)) {
    final known? => known != 0,
    null => null,
  };

  /// Whether [from] and [to] have more in common than null.
  bool _sharesValues(_Kind from, _Kind? to) {
    if (from == _Value.managed || to == null || to == _Value.managed) {
      return true;
    }
    if (from is _Record && to is _Record) return from.shape == to.shape;
    int family(_Kind kind) => switch (kind) {
      _Instances() || _Pointer() => 0,
      _Value.string || _Value.optionalString => 1,
      _Value.boolean || _Value.optionalBoolean => 2,
      _Functions() => 3,
      _Record() => 4,
      _Value.nullValue => 5,
      _ => _numbers(kind) == null ? 6 : 7,
    };
    return family(from) == family(to);
  }

  /// [Assignment](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15922-L15967)
  /// The expression keeps the right operand's representation, even when
  /// a dynamic check unboxes the value for a setter or variable.
  ({_Typed result, _Typed checked}) _incoming(Node rhs, DartType type) {
    final value = _expression(rhs);
    _showAs(type, value, rhs);
    return (
      result: value,
      checked: _checked(type, value, own: scope.resolve(_typeOf(rhs))),
    );
  }

  _Typed _evaluated(Node node, DartType type) => _incoming(node, type).checked;

  /// Whether what is known of [value] says that it has the type [type].
  bool _proves(_Typed value, DartType type) {
    if (_assignable(type, value.kind)) return true;
    final own = value.type;
    if (own == null) return false;
    final canBeNull = value.kind == _Value.nullValue || _admitsNull(value.kind);
    return model.isSubtypeOf(
      canBeNull ? own : model.promoteToNonNull(own),
      type,
    );
  }

  bool _admitsNull(_Kind kind) => switch (kind) {
    _Instances(:final nullable) ||
    _Functions(:final nullable) ||
    _Record(:final nullable) ||
    _Memory(:final nullable) => nullable,
    _Numbers(:final none) => none,
    _Value.managed || _Value.optionalString || _Value.optionalBoolean => true,
    _ => false,
  };

  /// Whether every value of [actual] has the type [type].
  bool _assignable(DartType type, _Kind actual) {
    type = scope.resolve(type);
    bool fits(DartType own) => model.isSubtypeOf(own, type);
    final nullable = fits(model.nullType);
    return switch (actual) {
      _Memory(type: final own, nullable: final none) =>
        (nullable || !none) &&
            type is InterfaceType &&
            _isPrimitive(type.element) &&
            type.element.name == own.name,
      _Storage() || _Suspended() => _declared(type) == actual,
      _Pointer(type: final own) => fits(own),
      final _Record record => _recordFits(record, type),
      _Functions(:final targets, type: final own, nullable: final none) =>
        (nullable || !none) &&
            (own == null
                ? targets.every((t) => fits(_typeOfTarget(t)))
                : fits(own)),
      final _Instances kind =>
        (nullable || !kind.nullable) && sources._boundsOf(kind).every(fits),
      _Numbers(:final none, :final integer, :final floating) =>
        (nullable || !none) &&
            (!integer || fits(model.intType)) &&
            (!floating || fits(model.doubleType)),
      _Value.optionalString => nullable && fits(model.stringType),
      _Value.optionalBoolean => nullable && fits(model.boolType),
      _Value.managed =>
        type is DynamicType ||
            type is VoidType ||
            type.isDartCoreObject && nullable,
      _ => switch (_coreType(actual)) {
        final core? => fits(core),
        null => _declared(type) == actual,
      },
    };
  }

  /// Whether a value of [kind] that is not null can have the type [type], as
  /// far as the kind alone tells.
  bool _canHave(_Kind kind, DartType type) {
    // A kind that tells a type is never that of a future.
    if (type case InterfaceType(
      isDartAsyncFutureOr: true,
      typeArguments: [final held],
    )) {
      return _canHave(kind, held);
    }
    bool fits(DartType own) => model.isSubtypeOf(own, type);
    return switch (kind) {
      _Record() => type is RecordType || fits(model.recordClass),
      _Numbers(:final integer, :final floating) =>
        integer && fits(model.intType) || floating && fits(model.doubleType),
      _ => switch (_coreType(kind)) {
        final core? => fits(core),
        null => true,
      },
    };
  }

  InterfaceType? _coreType(_Kind kind) => sources._coreType(kind);
}

extension on LibraryMir {
  /// The type of a value whose kind alone says it.
  InterfaceType? _coreType(_Kind kind) {
    return switch (kind) {
      _Value.nullValue => model.nullType,
      _Value.integer => model.intType,
      _Value.boolean => model.boolType,
      _Value.string => model.stringType,
      _Value.floating => model.doubleType,
      _ => null,
    };
  }
}

/// Whether a value of [kind] can be null.
bool _canBeNull(_Kind kind) => switch (kind) {
  _Instances(:final nullable) ||
  _Memory(:final nullable) ||
  _Record(:final nullable) ||
  _Functions(:final nullable) => nullable,
  _Numbers(:final none) => none,
  _Value.nullValue ||
  _Value.managed ||
  _Value.optionalString ||
  _Value.optionalBoolean => true,
  _ => false,
};

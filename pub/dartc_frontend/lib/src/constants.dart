part of '../dartc_frontend.dart';

/// A constant's fields in layout order. A referenced constant takes the
/// place of a raw word at final link. No entry points into the mutable heap.
typedef ConstantData = ({
  int tag,
  String? text,
  List<({int bits, String? reference})> fields,
});

typedef _Word = ({int bits, String? reference});

_Word _bits(int value) => (bits: value, reference: null);
_Word _address(String symbol) => (bits: 0, reference: symbol);
int _doubleBits(double n) => (ByteData(8)..setFloat64(0, n)).getInt64(0);

/// Intern immutable data by class and field identity. Children already
/// have a canonical index, so one lookup never compares a whole subtree.
/// [Constant objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12590-L12606)
final class _Constants() {
  final data = <String, ConstantData>{};
  final _keys = <(int, String), String>{};

  // A constant can reach the same evaluated child by many paths.
  // Visit that child once. Distinct expressions still use the structural
  // key in add, including the exact bits of each numeric field.
  final objects = Map<DartObject, _Word>.identity();
  final isData = Map<DartObject, bool>.identity();

  /// The functions that make the other objects when they are first asked for.
  final made = <DartObject, Declaration>{};

  /// The symbol of the data that comes later for [key], which no field is.
  String reserve(String key) =>
      _keys.putIfAbsent((-1, key), () => 'dartc.constant.${_keys.length}');

  /// The constant with these [fields]. Its [types] tell it from others where
  /// no field does.
  String add(int tag, List<_Word> fields, {String? text, String types = ''}) {
    final own = text ?? fields.map((v) => v.reference ?? v.bits).join(',');
    final key = '$types$own';
    return _keys.putIfAbsent((tag, key), () {
      final symbol = 'dartc.constant.${_keys.length}';
      data[symbol] = (tag: tag, text: text, fields: fields);
      return symbol;
    });
  }
}

extension on LibraryMir {
  ConstantReference _string(String text) {
    final tags = _generalTags;
    final wide = text.codeUnits.any((u) => u > 0xff);
    return ConstantReference(
      _constants.add(wide ? tags.wide : tags.narrow, const [], text: text),
      text: text,
    );
  }

  /// The words of [value] in the lanes of a field of [kind].
  List<_Word> _constantField(DartObject value, _Kind kind) {
    if (kind is _Record) {
      if (value.isNull) return [for (final _ in kind.lanes) _bits(0)];
      final fields = _constantFields(value, kind);
      return [
        if (kind._flagged) _bits(1),
        for (final (i, f) in fields.indexed)
          ..._constantField(f, kind.fields[i]),
      ];
    }
    if (kind is! _Numbers) return [_constantWord(value, kind)];
    final (lane, bits) = switch ((value.toIntValue(), value.toDoubleValue())) {
      (final n?, _) => (_Numbers.integerLane, n),
      (_, final n?) => (_Numbers.floatingLane, _doubleBits(n)),
      _ => (_Numbers.nullLane, 0),
    };
    return [_bits(lane), _bits(bits)];
  }

  List<DartObject> _constantFields(DartObject value, _Record kind) {
    final (:positional, :named) = value.toRecordValue()!;
    return [...positional, for (final name in kind.names) named[name]!];
  }

  /// Preserve the variable's declared representation, including singletons
  /// and the low bits of a small integer in a general field.
  _Word _constantWord(DartObject value, _Kind kind) {
    if (value.isNull) return _bits(0);
    if (value.toStringValue() case final text?) {
      return _address(_string(text).symbol);
    }
    final general = kind == _Value.managed;
    if (value.toBoolValue() case final flag?) {
      if (kind == _Value.boolean) return _bits(flag ? 1 : 0);
      _generalScalars.add(.boolean);
      return _bits(flag ? trueWord : falseWord);
    }
    if (value.toIntValue() case final n?) {
      if (!general) return _bits(n);
      _generalScalars.add(.integer);
      if ((n << 1) >> 1 == n) return _bits((n << 1) | 1);
      return _address(_constants.add(_generalTags.integer, [_bits(n)]));
    }
    if (value.toDoubleValue() case final n?) {
      final bits = _bits(_doubleBits(n));
      if (!general) return bits;
      _generalScalars.add(.floating);
      return _address(_constants.add(_generalTags.floating, [bits]));
    }
    if (value.type case final RecordType type) {
      final box = _makeBox(_declared(type) as _Record);
      return _address(
        _constants.add(box.tag, [
          for (final (i, f) in _constantFields(value, box.kind).indexed)
            _constantWord(f, box.kind.fields[i]),
        ]),
      );
    }
    if (_constantFunction(value) case final function?) {
      final target = _closures.target(function);
      _closures.opened.add(target);
      return _address(
        _constantInstance(target, target.tag, function.types, const []),
      );
    }
    return _constantObject(_constantClass(value), value, general: general);
  }

  /// The function that a constant function object runs, if [value] is one.
  _Routine? _constantFunction(DartObject value) {
    final e = value.toFunctionValue()?.baseElement, type = value.type;
    if (e == null || type is! FunctionType) return null;
    final generic = _Routine(e, const [], alias: aliasOf(value));
    if (type.typeParameters.isNotEmpty) return generic;
    return generic.instantiate([
      for (final t in instantiation(value)) normalize(t, e.library.typeSystem),
    ]);
  }

  _Class _constantClass(DartObject value) {
    final type = _constantType(value);
    if (type is! InterfaceType || !_isData(value)) throw const _OutsideSlice();
    if (value.toTypeValue() != null) return _typeClass;
    if (value.toSymbolValue() != null) return _symbolClass;
    return value.toListValue() == null
        ? _objects.at(type)
        : _objects.own('_UnmodifiableList', type.typeArguments);
  }

  /// Whether [value] is made of words that are known now. The hash codes of
  /// the keys in a set or map are not.
  bool _isData(DartObject value) => _constants.isData.putIfAbsent(value, () {
    if (value.toTypeValue() != null || value.toSymbolValue() != null) {
      return true;
    }
    if (value.toSetValue() != null || value.toMapValue() != null) return false;
    if (value.toListValue() case final elements?) {
      return elements.every(_isData);
    }
    if (value.toRecordValue() case (:final positional, :final named)) {
      return positional.followedBy(named.values).every(_isData);
    }
    return value.type is! InterfaceType ||
        _constantParts(value).values.every(_isData);
  });

  List<_Word> _heldWords(_Storage kind, List<DartObject> values) => [
    for (final value in values) ..._constantField(value, kind.held),
  ];

  /// The storage of a constant list, set or map.
  _Word _constantSlots(_Storage kind, List<_Word> words) {
    if (kind.elements != .bytes) {
      final count = kind.traced ? words.length : 8 * words.length;
      return _address(_constants.add(0, [_bits(0), _bits(count), ...words]));
    }
    final bytes = Uint8List((words.length + 7) & ~7);
    for (final (i, word) in words.indexed) {
      bytes[i] = word.bits;
    }
    return _address(
      _constants.add(0, [
        _bits(0),
        _bits(words.length),
        for (final word in bytes.buffer.asInt64List()) _bits(word),
      ]),
    );
  }

  _Word _constantObject(_Class c, DartObject value, {bool general = false}) {
    if (general) _makeGeneral(c.kind);
    if (value.toTypeValue() case final type?) {
      return _typeObject(type, value.type!.element!.library!);
    }
    if (value.toSymbolValue() case final name?) {
      return _symbolObject(name, privacyOf(value));
    }
    return _constants.objects.putIfAbsent(value, () => _instanceData(c, value));
  }

  _Word _instanceData(_Class c, DartObject value) {
    final types = (_constantType(value) as InterfaceType).typeArguments;
    _objects.create(c);
    if (value.toListValue() case final elements?) {
      return _listData(
        c,
        types,
        elements.length,
        (kind) => _heldWords(kind, elements),
      );
    }
    final given = _constantParts(value);
    return _address(
      _constantInstance(c, c.tag, types, [
        if (c.element is EnumElement) _bits(_enumIndex(value)),
        for (final MapEntry(key: field, value: place) in c.fields.entries)
          ..._constantField(given[field]!, place.kind),
      ]),
    );
  }

  _Word _listData(
    _Class c,
    List<DartType> types,
    int length,
    List<_Word> Function(_Storage kind) words,
  ) => _address(
    _constantInstance(c, c.tag, types, [
      for (final MapEntry(key: field, value: place) in c.fields.entries)
        if (place.kind case final _Storage kind
            when field.field.name == '_slots')
          _constantSlots(kind, words(kind))
        else
          _bits(length),
    ]),
  );

  /// The constant list of [objects], which have the type [element]. Whoever
  /// reads from a list can take what it gets for any object, but only the
  /// library reads the types that a type is made of, as what they are.
  _Word _constantList(DartType element, List<_Word> objects) {
    if (element != _anyType && objects.isNotEmpty) {
      if (_declared(element) case final _Instances kind) _makeGeneral(kind);
    }
    final c = _objects.own('_UnmodifiableList', [element]);
    _objects.create(c);
    return _listData(c, [element], objects.length, (_) => objects);
  }

  _Class get _symbolClass => _objects.own('_Symbol', const []);

  /// The constant for the symbol [name], which is private to a [library] if
  /// there is one.
  /// [Symbols](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9780-L9890)
  _Word _symbolObject(String name, [LibraryElement? library]) {
    final c = _symbolClass;
    _objects.create(c);
    final from = library != null && name.startsWith('_') ? library.uri : '';
    return _address(
      _constants.add(c.tag, [
        _address(_string(name).symbol),
        _address(_string('$from').symbol),
      ]),
    );
  }

  int _enumIndex(DartObject value) =>
      value.getField('index')?.toIntValue() ??
      _enumIndex(value.getField(_ofSuperclass)!);

  /// The values of the fields of an object.
  Map<_FieldOf, DartObject> _constantParts(DartObject value) {
    final given = <_FieldOf, DartObject>{};
    final type = _constantType(value) as InterfaceType;
    if (_hasOwnKind(type.element)) return given;
    // The evaluator keeps what each class declares apart, by name.
    DartObject? part = value;
    for (_Class? own = _objects.at(type); own != null; own = own.parent) {
      for (final f in _instanceFields(own.element)) {
        given[(field: f, nth: 0)] =
            part!.getField(f.name!) ?? (throw const _OutsideSlice());
      }
      part = part!.getField(_ofSuperclass);
    }
    return given;
  }
}

const _ofSuperclass = '(super)';

/// The function that gives the constant with this [number] among those made.
Declaration _madeName(int number) =>
    Declaration(library: 'dartc:constants', name: '$number');

/// The variable that has what `_kept` gives.
BindingWord _keptWord(Declaration id) => (getter: id, lane: 0, traced: true);

extension on _Builder {
  /// A constant object that [word] names.
  _Typed _object(_Word word, _Class c) =>
      .of(c.kind, _define(ConstantReference(word.reference!)));

  /// A constant has the kind of its value, whatever its variable declares.
  _Typed _constant(DartObject? value) {
    if (value == null) throw const _OutsideSlice();
    if (value.isNull) return _null;
    if (value.toBoolValue() case final flag?) return _flag(flag);
    if (value.toIntValue() case final n?) return _number(n);
    if (value.toDoubleValue() case final n?) return _double(n);
    if (value.toStringValue() case final text?) return _text(text);
    if (value.type case final RecordType type) {
      final kind = _declared(type);
      if (kind is! _Record) throw const _OutsideSlice();
      final fields = sources._constantFields(value, kind);
      return _Typed(kind, [
        if (kind._flagged) _literal(1),
        for (final (i, f) in fields.indexed)
          ..._as(_constant(f), kind.fields[i]).lanes,
      ]);
    }
    if (sources._constantFunction(value) case final function?) {
      return _code(function);
    }
    if (value.toTypeValue() case final type?) return _typeValue(type);
    if (!sources._isData(value)) return _madeConstant(value);
    final c = sources._constantClass(value);
    return _object(sources._constantObject(c, value), c);
  }

  /// Every evaluation gives the same object.
  _Typed _madeConstant(DartObject value) {
    final made = sources._constants.made;
    final id = made[value] ??= _madeName(made.length);
    final type = sources._constantType(value) as InterfaceType;
    final kind = sources._constantOwner(value, type).kind;
    return _kept(id, kind, (f) => f._makeConstant(value, type));
  }

  /// The object that [make] gives when it is first asked for, and the variable
  /// [id] ever after.
  _Typed _kept(Declaration id, _Kind kind, _Typed Function(_Builder) make) {
    final word = _keptWord(id);
    return _defer(id, const [], kind, (f, _) {
      final known = f._define(ReadBinding(word));
      return f._choose(known, () => .of(kind, known), () {
        final object = make(f);
        f._define(WriteBinding(word, object.word));
        return object;
      });
    });
  }

  _Typed _makeConstant(DartObject value, InterfaceType type) {
    final cls = sources._constantOwner(value, type);
    _Typed slots(DartType element, Iterable<DartObject> values) =>
        _madeSlots(_slotsOf(element), values.toList());
    if (value.toListValue() case final elements?) {
      final storage = slots(type.typeArguments.single, elements);
      return _newList(
        cls,
        type.typeArguments,
        storage,
        _number(elements.length),
      );
    }
    final map = value.toMapValue();
    final keys = map?.keys ?? value.toSetValue();
    if (keys == null) {
      return _newObject(cls, {
        for (final MapEntry(:key, :value)
            in sources._constantParts(value).entries)
          key: _constant(value),
      }, type.typeArguments);
    }
    final create = cls.element.getNamedConstructor('_')!;
    final object = _instantiate(_Routine(create, type.typeArguments), [
      slots(type.typeArguments.first, keys.cast()),
      _number(keys.length),
    ]);
    if (map == null) return object;
    final values = cls.fields.entries.firstWhere(
      (f) => f.key.field.name == '_values',
    );
    final given = slots(type.typeArguments.last, map.values.cast());
    _writeField(object.word, values.value, given);
    return object;
  }

  _Typed _madeSlots(_Storage kind, List<DartObject> values) {
    if (values.every(sources._isData)) {
      final word = sources._constantSlots(
        kind,
        sources._heldWords(kind, values),
      );
      return .of(kind, _define(ConstantReference(word.reference!)));
    }
    final slots = _createStorage(kind, null, [_number(values.length)]);
    for (final (i, value) in values.indexed) {
      _writeSlot(kind, slots.word, _literal(i), _constant(value));
    }
    return slots;
  }
}

extension on LibraryMir {
  /// Constants with the same elements and equal type arguments are identical.
  /// [Constants](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L1293-L1301)
  DartType _constantType(DartObject value) {
    final type = value.type!;
    return type is InterfaceType
        ? normalize(type, type.element.library.typeSystem)
        : type;
  }

  _Class _constantOwner(DartObject value, InterfaceType type) {
    final name = value.toListValue() != null
        ? '_UnmodifiableList'
        : value.toSetValue() != null
        ? 'ConstantSet'
        : value.toMapValue() != null
        ? 'ConstantMap'
        : null;
    return name == null
        ? _objects.at(type)
        : _objects.own(name, type.typeArguments);
  }
}

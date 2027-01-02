part of '../dartc_frontend.dart';

typedef _Word = ({int bits, String? reference});

_Word _bits(int value) => (bits: value, reference: null);
_Word _address(String symbol) => (bits: 0, reference: symbol);
int _doubleBits(double n) => (ByteData(8)..setFloat64(0, n)).getInt64(0);

/// Intern immutable data by class and field identity. Children already
/// have a canonical index, so one lookup never compares a whole subtree.
/// [Constant objects](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12592-L12608)
final class _Constants() {
  final _keys = <(int, String), String>{};

  /// What the program has of them.
  var data = <String, ConstantData>{};

  /// Forgets the program, so that another one can have them with the same symbols.
  void leave() {
    data = {};
    objects.clear();
    isData.clear();
    made.clear();
    old = const [];
  }

  // A constant can reach the same evaluated child by many paths.
  // Visit that child once. Distinct expressions still use the structural
  // key in add, including the exact bits of each numeric field.
  final objects = Map<Constant, _Word>.identity();
  final isData = Map<Constant, bool>.identity();

  /// The functions that make the other objects when they are first asked for.
  final made = <Constant, Declaration>{};

  /// Those that the last program had.
  var old = const <_StoredMade>[];

  /// The symbol of the data that comes later for [key], which no field is.
  String reserve(String key) => _keys.putIfAbsent((-1, key), () {
    final symbol = 'dartc.constant.${_keys.length}';
    _reserved.add(symbol);
    return symbol;
  });

  /// The symbols of all such data. What it has follows from the whole program,
  /// while any other symbol always has the same.
  final _reserved = <String>[];

  /// The constant with these [fields]. Its [types] tell it from others where
  /// no field does.
  String add(int tag, List<_Word> fields, {String? text, String types = ''}) {
    final own = text ?? fields.map((v) => v.reference ?? v.bits).join(',');
    final key = '$types$own';
    final symbol = _keys[(tag, key)] ??= 'dartc.constant.${_keys.length}';
    data[symbol] ??= (tag: tag, text: text, fields: fields);
    return symbol;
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
  List<_Word> _constantField(Constant value, _Kind kind) {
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
    final (lane, bits) = switch ((value.integer, value.floating)) {
      (final n?, _) => (_Numbers.integerLane, n),
      (_, final n?) => (_Numbers.floatingLane, _doubleBits(n)),
      _ => (_Numbers.nullLane, 0),
    };
    return [_bits(lane), _bits(bits)];
  }

  List<Constant> _constantFields(Constant value, _Record kind) {
    final (:positional, :named) = value.fields!;
    return [...positional, for (final name in kind.names) named[name]!];
  }

  /// Preserve the variable's declared representation, including singletons
  /// and the low bits of a small integer in a general field.
  _Word _constantWord(Constant value, _Kind kind) {
    if (value.isNull) return _bits(0);
    if (value.text case final text?) {
      return _address(_string(text).symbol);
    }
    final general = kind == _Value.managed;
    if (value.boolean case final flag?) {
      if (kind == _Value.boolean) return _bits(flag ? 1 : 0);
      _generalScalars.add(.boolean);
      return _bits(flag ? trueWord : falseWord);
    }
    if (value.integer case final n?) {
      if (!general) return _bits(n);
      _generalScalars.add(.integer);
      if ((n << 1) >> 1 == n) return _bits((n << 1) | 1);
      return _address(_constants.add(_generalTags.integer, [_bits(n)]));
    }
    if (value.floating case final n?) {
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
      _closures.open(target);
      return _address(
        _constantInstance(target, target.tag, function.types, const []),
      );
    }
    return _constantObject(_constantClass(value), value, general: general);
  }

  /// The function that a constant function object runs, if [value] is one.
  _Routine? _constantFunction(Constant value) {
    final function = value.function;
    if (function == null) return null;
    final (:element, :types, :alias) = function;
    _checkKernel(element);
    return _Routine(element, [for (final t in types) t.normal], alias: alias);
  }

  _Class _constantClass(Constant value) {
    final type = _constantType(value);
    if (type is! InterfaceType || !_isData(value)) throw const _OutsideSlice();
    if (value.about != null) return _typeClass;
    if (value.symbol != null) return _symbolClass;
    return value.elements == null
        ? _objects.at(type)
        : _objects.own('_UnmodifiableList', type.typeArguments);
  }

  /// Whether [value] is made of words that are known now. The hash codes of
  /// the keys in a set or map are not.
  bool _isData(Constant value) => _constants.isData.putIfAbsent(value, () {
    if (value.about != null || value.symbol != null) {
      return true;
    }
    if (value.members != null || value.entries != null) return false;
    if (value.elements case final elements?) {
      return elements.every(_isData);
    }
    if (value.fields case (:final positional, :final named)) {
      return positional.followedBy(named.values).every(_isData);
    }
    return value.type is! InterfaceType ||
        _constantParts(value).values.every(_isData);
  });

  List<_Word> _heldWords(_Storage kind, List<Constant> values) => [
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

  _Word _constantObject(_Class c, Constant value, {bool general = false}) {
    if (general) _makeGeneral(c.kind);
    if (value.about case final type?) return _typeObject(type);
    if (value.symbol case final name?) {
      return _symbolObject(name, value.privacy);
    }
    return _constants.objects.putIfAbsent(value, () => _instanceData(c, value));
  }

  _Word _instanceData(_Class c, Constant value) {
    final types = (_constantType(value) as InterfaceType).typeArguments;
    _objects.create(c);
    if (value.elements case final elements?) {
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
        if (c.element is EnumElement) _bits(value.enumIndex!),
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

  /// The constant object of [c] with [words], first those of its fields.
  String _objectWith(_Class c, List<_Word> words) =>
      _constants.add(c.tag, _heldBy(c, words));

  /// Takes note of what the fields of an object of [c] with [words] hold.
  List<_Word> _heldBy(_Class c, List<_Word> words) {
    for (final field in c.fields.values) {
      final (:bits, :reference) = words[field.slot];
      _hold(field, bits == 0 && reference == null ? null : _Value.address);
    }
    return words;
  }

  _Class get _symbolClass => _objects.own('_Symbol', const []);

  /// The constant for the symbol [name], which is private to a [library] if
  /// there is one.
  /// [Symbols](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L9782-L9892)
  _Word _symbolObject(String name, [LibraryElement? library]) {
    final c = _symbolClass;
    _objects.create(c);
    final from = library != null && name.startsWith('_') ? library.uri : '';
    return _address(
      _objectWith(c, [
        _address(_string(name).symbol),
        _address(_string('$from').symbol),
      ]),
    );
  }

  /// The values of the fields of an object.
  Map<_FieldOf, Constant> _constantParts(Constant value) {
    final given = <_FieldOf, Constant>{};
    final type = _constantType(value) as InterfaceType;
    if (_hasOwnKind(type.element)) return given;
    for (_Class? own = _objects.at(type); own != null; own = own.parent) {
      for (final f in _instanceFields(own.element)) {
        given[_FieldOf(f)] = value[f] ?? (throw const _OutsideSlice());
      }
    }
    return given;
  }
}

/// The variable that has what `_kept` gives.
BindingWord _keptWord(Declaration id) => BindingWord(id, 0, traced: true);

extension on _Builder {
  /// A constant object that [word] names.
  _Typed _object(_Word word, _Class c) =>
      .of(c.kind, _define(ConstantReference(word.reference!)));

  /// A constant has the kind of its value, whatever its variable declares.
  _Typed _constant(Constant? value) {
    if (value == null) throw const _OutsideSlice();
    if (value.isNull) return _null;
    if (value.boolean case final flag?) return _flag(flag);
    if (value.integer case final n?) return _number(n);
    if (value.floating case final n?) return _double(n);
    if (value.text case final text?) return _text(text);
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
    if (value.about case final type?) return _typeValue(type);
    if (!sources._isData(value)) return _madeConstant(value);
    final c = sources._constantClass(value);
    return _object(sources._constantObject(c, value), c);
  }

  /// Every evaluation gives the same object.
  _Typed _madeConstant(Constant value) {
    final made = sources._constants.made;
    final id = made[value] ??= Declaration(
      library: 'dartc:constants',
      name: sources._keyOfConstant(value),
    );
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

  _Typed _makeConstant(Constant value, InterfaceType type) {
    final cls = sources._constantOwner(value, type);
    _Typed slots(DartType element, Iterable<Constant> values) =>
        _madeSlots(_slotsOf(element), values.toList());
    if (value.elements case final elements?) {
      final storage = slots(type.typeArguments.single, elements);
      return _newList(
        cls,
        type.typeArguments,
        storage,
        _number(elements.length),
      );
    }
    final map = value.entries;
    final keys = map?.keys ?? value.members;
    if (keys == null) {
      return _newObject(cls, {
        for (final MapEntry(:key, :value)
            in sources._constantParts(value).entries)
          key: _constant(value),
      }, type.typeArguments);
    }
    final create = cls.element.getConstructor('_')!;
    final object = _instantiate(_Routine(create, type.typeArguments), [
      slots(type.typeArguments.first, keys),
      _number(keys.length),
    ]);
    if (map == null) return object;
    final values = cls.fields.entries.firstWhere(
      (f) => f.key.field.name == '_values',
    );
    final given = slots(type.typeArguments.last, map.values);
    _writeField(object.word, values.value, given);
    return object;
  }

  _Typed _madeSlots(_Storage kind, List<Constant> values) {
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
  /// [Constants](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1293-L1301)
  DartType _constantType(Constant value) {
    final type = value.type;
    return type is InterfaceType ? type.normal : type;
  }

  _Class _constantOwner(Constant value, InterfaceType type) {
    final name = value.elements != null
        ? '_UnmodifiableList'
        : value.members != null
        ? 'ConstantSet'
        : value.entries != null
        ? 'ConstantMap'
        : null;
    return name == null
        ? _objects.at(type)
        : _objects.own(name, type.typeArguments);
  }
}

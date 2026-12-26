part of '../dartc_frontend.dart';

/// Some of the tags of the objects that a type admits: [count] from [first] on.
final class _Covered(
  final int first,
  final int count, {
  required final bool isList,
});

/// A type without its arguments and nullability. The type parameters among
/// the arguments of a function that are its own go by their numbers.
typedef _Shaped = ({
  _Word form,
  List<DartType> arguments,
  List<TypeParameterElement> bound,
  bool isNullable,
});

/// Where a type that the compiler knows has its text, if the program does not
/// make types. This is behind the fields that the class declares.
const _textSlot = 6;

/// The kinds of types in the order of `_TypeSort`.
enum _Sort() {
  top,
  bottom,
  nothing,
  object,
  futureOr,
  function,
  record,
  declared,
  functionShape,
  recordShape,
  parameter,
}

/// Types as constants of the libraries. A form refers to types that refer to
/// it in turn, so it gets its data when the program is complete.
extension on LibraryMir {
  _Class get _typeClass => _objects.own('_RuntimeType', const []);

  _Class get _typeForm => _objects.own('_TypeForm', const []);

  _Class get _shapeClass => _objects.own('_Shape', const []);

  _Class get _sortClass =>
      _objects.plainAt(_typeClass.element.library.getEnum('_TypeSort')!);

  /// The fields of a type that tell of classes whose instances have it: the
  /// first tag of a range, and how many it has in the lower half. Above that is
  /// the same of a second range, which has at most [_mostMore] tags. The third
  /// field has the other ranges.
  List<int> get _coverage => const [3, 4, 5];

  int get _mostMore => 0xfff;

  /// Every type at run time.
  InterfaceType get _anyType => _typeClass.type;

  /// The constant storage of [types].
  _Word _constantTypes(List<_Word> types) =>
      _constantSlots(_slotsNamed('_arguments'), types);

  /// The storage in the field [name] of every type.
  _Storage _slotsNamed(String name) {
    final fields = _typeClass.fields.entries;
    final field = fields.firstWhere((f) => f.key.field.name == name);
    return field.value.kind as _Storage;
  }

  _Kind get _typeKind => _declared(_anyType)!;

  /// The constant for [type]. Types that are subtypes of each other in their
  /// normal form are equal.
  /// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)
  _Word _typeObject(
    DartType type,
    LibraryElement library, [
    List<TypeParameterElement> bound = const [],
  ]) => _knownObject(type, library, bound).word;

  ({_Word word, int hash, DartType type}) _knownObject(
    DartType type,
    LibraryElement library,
    List<TypeParameterElement> bound,
  ) {
    final normal = type.normal;
    final key = normal.keyWithin(bound);
    if (_runtimeTypes[key] case final known?) return known;
    final shaped = _shapedType(normal, bound);
    final arguments = [
      for (final t in shaped.arguments) _knownObject(t, library, shaped.bound),
    ];
    var hash = _formHashes[shaped.form.reference]!;
    for (final a in arguments) {
      hash = (hash ^ a.hash) * _hashFactor;
      hash ^= hash >>> 29;
    }
    hash = hash & ~1 | (shaped.isNullable ? 1 : 0);
    final c = _typeClass;
    _objects.create(c);
    final symbol = _constants.add(c.tag, [
      shaped.form,
      _constantTypes([for (final a in arguments) a.word]),
      _bits(hash),
      // No range of tags. `_typeWithin` takes this for a type to fill.
      _bits(normal.isOpenBeyond(bound) ? -1 : 0),
      _bits(0),
      _constantSlots(_slotsNamed('_others'), const []),
    ]);
    return _runtimeTypes[key] = (
      word: _address(symbol),
      hash: hash,
      type: normal,
    );
  }

  /// Gives the types that a program can show what `_describedText` reads.
  void _showTypes() {
    for (final (:word, hash: _, :type) in _runtimeTypes.values) {
      if (type.isOpen) continue;
      _constants.data[word.reference]!.fields
        ..length = _textSlot
        ..addAll([if (!_makesTypes) _address(_string(typeText(type)).symbol)]);
    }
  }

  /// Tells each closed type the two longest ranges of tags whose values all
  /// have it, as the lists have one of their own beside other iterables. The
  /// tags have their numbers by now.
  void _coverTypes() {
    if (!_testsTypes) return;
    final values = [
      for (final c in _objects.created) ([c.tag], _boundOf(c)),
      ([for (final box in _madeBoxes) box.tag], model.recordClass),
      ([for (final t in _closures.targets) t.tag], model.functionClass),
      if (_general case final tags?) ...[
        ([tags.none], model.nullType),
        ([tags.integer], model.intType),
        ([tags.boolean], model.boolType),
        ([tags.floating], model.doubleType),
        ([tags.narrow, tags.wide], model.stringType),
      ],
    ];
    // A fixed type for a whole box can answer an is-test on its tag alone.
    late final records = [
      for (final box in _madeBoxes)
        if (_onlyType(box.made!, false) case final type?) ([box.tag], type),
    ];
    final below = <InterfaceElement, List<(List<int>, InterfaceType)>>{};
    final known = <int>{};
    for (final value in values) {
      final (tags, own) = value;
      known.addAll(tags);
      for (final t in [own, ...own.allSupertypes]) {
        (below[t.element] ??= []).add(value);
      }
    }
    for (final (:word, hash: _, :type) in _runtimeTypes.values) {
      if (type.isOpen) continue;
      final candidates = switch (type) {
        RecordType() => records,
        FunctionType() => const <(List<int>, InterfaceType)>[],
        InterfaceType(:final element) when !type.isDartAsyncFutureOr =>
          below[element] ?? const [],
        _ => values,
      };
      final within = {
        for (final (tags, own) in [
          ...candidates,
          if (type.isNullable) ...?below[model.nullType.element],
        ])
          if (model.isSubtypeOf(own, type)) ...tags,
      };
      if (within.isEmpty) continue;
      final ranges = [
        for (final (first, last) in _tags.ranges(
          within,
          (tag) => !known.contains(tag),
        ))
          _Covered(
            _tags[first],
            _tags[last + 1] - _tags[first],
            isList: _Tags.isList(first),
          ),
      ]..sort((a, b) => b.count - a.count);
      // A test looks at the lists first, which are the most frequent.
      if (ranges case [_, _Covered(isList: true), ...]) {
        ranges.insert(0, ranges.removeAt(1));
      }
      final _Covered(:first, :count) = ranges.first;
      final hasSecond =
          ranges.length > 1 &&
          ranges[1].first <= 0xfffff &&
          ranges[1].count <= _mostMore;
      final second = hasSecond ? ranges[1].first << 12 | ranges[1].count : 0;
      final fields = _constants.data[word.reference]!.fields;
      final [one, counts, others] = _coverage;
      fields[one] = _bits(first);
      fields[counts] = _bits(count | second << 32);
      fields[others] = _constantSlots(_slotsNamed('_others'), [
        for (final range in ranges.skip(hasSecond ? 2 : 1))
          _bits(range.first << 32 | range.count),
      ]);
    }
  }

  /// [type], which is in its normal form, as a form and the rest.
  _Shaped _shapedType(DartType type, List<TypeParameterElement> bound) {
    _Shaped shaped(
      _Sort sort,
      String key, [
      List<DartType> arguments = const [],
      List<TypeParameterElement> own = const [],
    ]) => (
      form: _form(sort, key, type),
      arguments: arguments,
      bound: own,
      isNullable: type.isNullable,
    );
    switch (type) {
      case DynamicType() || VoidType():
        return shaped(.top, type.key);
      case NeverType():
        return shaped(.bottom, 'Never');
      case TypeParameterType(:final element):
        final i = bound.lastIndexOf(element);
        final number = i < 0 ? _numbered.indexOf(element) : i - bound.length;
        return shaped(.parameter, '$number');
      case RecordType():
        final names = type.namedFields.map((f) => f.name!).join(',');
        final count = type.positionalFields.length;
        return shaped(.recordShape, '$count{$names}', type.fields, bound);
      case FunctionType(:final typeParameters, :final formalParameters):
        if (typeParameters.isNotEmpty) _namesGenericFunctions = true;
        final names = [
          for (final p in formalParameters)
            '${p.isRequired ? '!' : '?'}${p.isNamed ? p.name : ''}',
        ];
        final own = [...bound, ...typeParameters];
        return shaped(
          .functionShape,
          '${typeParameters.length}(${names.join(',')})',
          [
            type.returnType,
            for (final p in formalParameters) p.type,
            for (final p in typeParameters) p.bound,
          ],
          own,
        );
      case InterfaceType(:final element, :final typeArguments):
        final sort = type.isDartCoreNull
            ? _Sort.nothing
            : type.isDartCoreObject
            ? _Sort.object
            : type.isDartAsyncFutureOr
            ? _Sort.futureOr
            : type.isDartCoreFunction
            ? _Sort.function
            : type.isDartCoreRecord
            ? _Sort.record
            : _Sort.declared;
        final name = '${element.name} ${element.library.uri}';
        return shaped(sort, name, typeArguments, bound);
    }
  }

  /// The constant for the form of [type], which [key] tells from others.
  _Word _form(_Sort sort, String key, DartType type) {
    final name = '${sort.name} $key';
    final symbol = _constants.reserve(name);
    if (!_formHashes.containsKey(symbol)) {
      if (sort == .futureOr) _namesFutureOr = true;
      _formHashes[symbol] = name.codeUnits.fold(
        0,
        (hash, unit) => (hash ^ unit) * _hashFactor,
      );
      _forms.add((symbol: symbol, sort: sort, key: key, type: type));
      // A boxed record can need its form without ever making a Type.
      _objects
        ..create(_typeForm)
        ..create(_sortClass);
    }
    return _address(symbol);
  }

  /// Gives every form its data, which can refer to others. A subtype test looks
  /// for the class that it asks for among the supertypes of a form, so only
  /// those of classes that have a form for another reason are there.
  void _describeForms() {
    final library = _objects.ownClass('_TypeForm').library;
    final known = <InterfaceElement>{};
    final waiting = <InterfaceElement, List<InterfaceType>>{};
    // The type arguments of supertypes can add forms.
    for (var i = 0; i < _forms.length; i++) {
      final (symbol: _, :sort, key: _, :type) = _forms[i];
      final own = _formSupertypes(sort, type);
      if (type is InterfaceType) known.add(type.element);
      for (final t in own.followedBy(
        type is InterfaceType
            ? waiting.remove(type.element) ?? const <InterfaceType>[]
            : const <InterfaceType>[],
      )) {
        if (sort != .declared || known.contains(t.element)) {
          _typeObject(t, library);
        } else {
          (waiting[t.element] ??= []).add(t);
        }
      }
    }
    for (var i = 0; i < _forms.length; i++) {
      final (:symbol, :sort, :key, :type) = _forms[i];
      _constants.data[symbol] = (
        tag: _typeForm.tag,
        text: null,
        fields: _formData(sort, key, type, known),
      );
    }
  }

  List<_Word> _formData(
    _Sort sort,
    String key,
    DartType type,
    Set<InterfaceElement> known,
  ) {
    final library = _objects.ownClass('_TypeForm').library;
    final name = switch (type) {
      InterfaceType(:final element) => element.name,
      _ when sort == .top || sort == .bottom => key,
      _ => '',
    };
    return [
      _address(_constants.add(_sortClass.tag, [_bits(sort.index)])),
      _bits(
        sort == .parameter
            ? int.parse(key)
            : _formHashes[_constants.reserve('${sort.name} $key')]!,
      ),
      _address(_string(name).symbol),
      _shapeOf(type),
      _constantTypes([
        for (final t in _formSupertypes(sort, type))
          if (known.contains(t.element)) _typeObject(t, library),
      ]),
    ];
  }

  /// The constant for what [type] takes or holds, which is nothing unless it is
  /// one of functions or records.
  _Word _shapeOf(DartType type) {
    var names = const Iterable<String>.empty(), required = const <bool>[];
    var positional = 0, needed = 0, parameters = 0;
    switch (type) {
      case RecordType(:final positionalFields, :final namedFields):
        names = namedFields.map((f) => f.name!);
        positional = positionalFields.length;
      case FunctionType(:final formalParameters, :final typeParameters):
        final named = formalParameters.where((p) => p.isNamed);
        names = named.map((p) => p.name!);
        required = [for (final p in named) p.isRequired];
        positional = formalParameters.length - named.length;
        needed = formalParameters.where((p) => p.isRequiredPositional).length;
        parameters = typeParameters.length;
      default:
        break;
    }
    final c = _shapeClass;
    _objects.create(c);
    return _address(
      _constants.add(c.tag, [
        _constantList(model.stringType, [
          for (final n in names) _address(_string(n).symbol),
        ]),
        _bits(positional),
        _bits(needed),
        _constantList(model.boolType, [
          for (final r in required) _bits(r ? 1 : 0),
        ]),
        _bits(parameters),
      ]),
    );
  }

  /// The type of null for Never, the future for a FutureOr, and otherwise the
  /// types that a class implements.
  Iterable<InterfaceType> _formSupertypes(_Sort sort, DartType type) {
    if (sort == .bottom) return [model.nullType];
    if (sort == .futureOr) {
      return [model.futureType(_number(0).type)];
    }
    if (sort != .declared || !_testsTypes) return const [];
    final element = (type as InterfaceType).element;
    final numbers = [
      for (final (i, _) in element.typeParameters.indexed) _number(i).type,
    ];
    return [
      for (final t in element.allSupertypes)
        if (!t.isDartCoreObject)
          substitute(t, element.typeParameters, numbers) as InterfaceType,
    ];
  }

  /// The type parameter that goes by the number [i].
  TypeParameterElement _number(int i) {
    while (_numbered.length <= i) {
      _numbered.add(model.freshVariable('\$${_numbered.length}'));
    }
    return _numbered[i];
  }
}

/// An odd number of evenly spread bits.
const _hashFactor = 0x9e3779b97f4a7c1;

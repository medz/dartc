part of '../dartc_frontend.dart';

/// A type without its arguments and nullability. The type parameters among
/// the arguments of a function that are its own go by their numbers.
typedef _Shaped = ({
  _Word form,
  List<DartType> arguments,
  List<TypeParameterElement> bound,
  bool isNullable,
});

/// The constant for a type, which is an instance of `owner`.
typedef _KnownObject = ({_Word word, _Class owner, int hash, DartType type});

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

  /// The class of the types that keep their text.
  _Class get _toldType => _objects.own('_ToldType', const []);

  _Class get _typeForm => _objects.own('_TypeForm', const []);

  _Class get _sortClass =>
      _objects.classes[_typeClass.element.library.getEnum('_TypeSort')]!;

  /// The fields of a type that tell of classes whose instances have it.
  List<int> get _coverage => const [4, 5];

  /// Every type at run time.
  InterfaceType get _anyType => _typeClass.type;

  _Kind get _typeKind => _declared(_anyType)!;

  /// The constant for [type]. Types that are subtypes of each other in their
  /// normal form are equal.
  /// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)
  /// The first [function] of a type tells the order of its named parameters.
  _Word _typeObject(
    DartType type,
    LibraryElement library, {
    ExecutableElement? function,
    List<TypeParameterElement> bound = const [],
  }) => _knownObject(type, library, function, bound).word;

  _KnownObject _knownObject(
    DartType type,
    LibraryElement library, [
    ExecutableElement? function,
    List<TypeParameterElement> bound = const [],
  ]) {
    final normal = normalize(type, library.typeSystem);
    final key = _typeKey(normal, bound);
    if (_runtimeTypes[key] case final known?) return known;
    final shaped = _shapedType(normal, bound);
    final arguments = [
      for (final t in shaped.arguments)
        _knownObject(t, library, null, shaped.bound),
    ];
    var hash = _formHashes[shaped.form.reference]!;
    if (shaped.isNullable) hash = ~hash;
    for (final a in arguments) {
      hash = (hash ^ a.hash) * _hashFactor;
      hash ^= hash >>> 29;
    }
    final isTold =
        arguments.any((a) => a.owner == _toldType) ||
        _namesMore(normal, function, bound);
    final c = isTold ? _toldType : _typeClass;
    _objects
      ..create(c)
      ..create(_sortClass);
    final symbol = _constants.add(c.tag, [
      shaped.form,
      _constantList(_anyType, [for (final a in arguments) a.word]),
      _bits(shaped.isNullable ? 1 : 0),
      _bits(hash),
      for (final _ in _coverage) _bits(0),
      if (isTold) _address(_string(typeText(normal, function)).symbol),
    ]);
    return _runtimeTypes[key] = (
      word: _address(symbol),
      owner: c,
      hash: hash,
      type: normal,
    );
  }

  /// Whether the text of [type] has names, or an order of them, that its form
  /// does not have. Those among [bound] and its own go by numbers there.
  bool _namesMore(
    DartType type,
    ExecutableElement? function,
    List<TypeParameterElement> bound,
  ) {
    if (type is TypeParameterType) return bound.contains(type.element);
    if (type is! FunctionType) return false;
    if (type.typeParameters.isNotEmpty) return true;
    Iterable<String> named(List<FormalParameterElement> parameters) =>
        parameters.where((p) => p.isNamed).map((p) => p.name!);
    return function != null &&
        named(function.formalParameters).join(',') !=
            named(type.formalParameters).join(',');
  }

  /// Gives the types that do not keep their text what `_describedText` reads.
  void _showTypes() {
    for (final (:word, :owner, hash: _, :type) in _runtimeTypes.values) {
      if (owner != _typeClass) continue;
      _constants.data[word.reference]!.fields
        ..length = _textSlot
        ..addAll([if (!_makesTypes) _address(_string(typeText(type)).symbol)]);
    }
  }

  /// Tells each closed type the longest range of tags whose values all have
  /// it. These have their numbers by now.
  void _coverTypes() {
    if (!_testsTypes) return;
    final values = [
      for (final c in _objects.created) ([c.tag], _boundOf(c)),
      ([for (final r in _records.values) r.tag], _provider.recordType),
      ([for (final t in _closures.targets) t.tag], _provider.functionType),
      if (_general case final tags?) ...[
        ([tags.none], _provider.nullType),
        ([tags.integer], _provider.intType),
        ([tags.boolean], _provider.boolType),
        ([tags.floating], _provider.doubleType),
        ([tags.narrow, tags.wide], _provider.stringType),
      ],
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
    for (final (:word, owner: _, hash: _, :type) in _runtimeTypes.values) {
      if (_isOpen(type)) continue;
      final candidates = switch (type) {
        FunctionType() || RecordType() => const <(List<int>, InterfaceType)>[],
        InterfaceType(:final element) when !type.isDartAsyncFutureOr =>
          below[element] ?? const [],
        _ => values,
      };
      final within = {
        for (final (tags, own) in [
          ...candidates,
          if (type.nullabilitySuffix != .none)
            ...?below[_provider.nullType.element],
        ])
          if (_system.isSubtypeOf(own, type)) ...tags,
      };
      if (within.isEmpty) continue;
      final (first, count) = _tags
          .ranges(within, (tag) => !known.contains(tag))
          .map((r) => (_tags[r.$1], _tags[r.$2 + 1] - _tags[r.$1]))
          .reduce((a, b) => b.$2 > a.$2 ? b : a);
      final fields = _constants.data[word.reference]!.fields;
      fields[_coverage.first] = _bits(first);
      fields[_coverage.last] = _bits(count);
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
      isNullable: type.nullabilitySuffix != .none,
    );
    switch (type) {
      case DynamicType() || VoidType():
        return shaped(.top, type.getDisplayString());
      case NeverType():
        return shaped(.bottom, 'Never');
      case TypeParameterType(:final element):
        final i = bound.indexOf(element);
        final number = i < 0 ? _numbered.indexOf(element) : ~i;
        return shaped(.parameter, '$number');
      case RecordType():
        final names = type.namedFields.map((f) => f.name).join(',');
        final count = type.positionalFields.length;
        return shaped(.recordShape, '$count{$names}', _fieldTypes(type), bound);
      case FunctionType(:final typeParameters, :final formalParameters):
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
            for (final p in typeParameters)
              p.bound ?? _provider.objectQuestionType,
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
      default:
        throw const _OutsideSlice();
    }
  }

  /// The constant for the form of [type], which [key] tells from others.
  _Word _form(_Sort sort, String key, DartType type) {
    final name = '${sort.name} $key';
    final symbol = _constants.reserve(name);
    if (!_formHashes.containsKey(symbol)) {
      _formHashes[symbol] = name.codeUnits.fold(
        0,
        (hash, unit) => (hash ^ unit) * _hashFactor,
      );
      _forms.add((symbol: symbol, sort: sort, key: key, type: type));
      _objects.create(_typeForm);
    }
    return _address(symbol);
  }

  /// Gives every form its data, which can refer to others.
  void _describeForms() {
    for (var i = 0; i < _forms.length; i++) {
      final (:symbol, :sort, :key, :type) = _forms[i];
      _constants.data[symbol] = (
        tag: _typeForm.tag,
        text: null,
        fields: _formData(sort, key, type),
      );
    }
  }

  List<_Word> _formData(_Sort sort, String key, DartType type) {
    final library = _objects.ownClass('_TypeForm').library;
    final provider = library.typeProvider;
    _Word texts(Iterable<String> names) => _constantList(provider.stringType, [
      for (final n in names) _address(_string(n).symbol),
    ]);
    final parameters = type is FunctionType
        ? type.formalParameters
        : const <FormalParameterElement>[];
    final named = parameters.where((p) => p.isNamed);
    final positional = switch (type) {
      RecordType(:final positionalFields) => positionalFields.length,
      _ => parameters.length - named.length,
    };
    return [
      _address(_constants.add(_sortClass.tag, [_bits(sort.index)])),
      _bits(
        sort == .parameter
            ? int.parse(key)
            : _formHashes[_constants.reserve('${sort.name} $key')]!,
      ),
      _address(
        _string(type is InterfaceType ? type.element.name! : key).symbol,
      ),
      texts(switch (type) {
        RecordType(:final namedFields) => namedFields.map((f) => f.name),
        _ => named.map((p) => p.name!),
      }),
      _bits(positional),
      _bits(parameters.where((p) => p.isRequiredPositional).length),
      _constantList(provider.boolType, [
        for (final p in named) _bits(p.isRequired ? 1 : 0),
        if (type case RecordType(:final namedFields))
          for (final _ in namedFields) _bits(0),
      ]),
      _bits(type is FunctionType ? type.typeParameters.length : 0),
      _constantList(_anyType, [
        for (final t in _formSupertypes(sort, type, provider))
          _typeObject(t, library),
      ]),
    ];
  }

  /// The type of null for Never, the future for a FutureOr, and otherwise the
  /// types that a class implements.
  Iterable<DartType> _formSupertypes(
    _Sort sort,
    DartType type,
    TypeProvider provider,
  ) {
    if (sort == .bottom) return [provider.nullType];
    if (sort == .futureOr) {
      return [
        provider.futureType(_number(0).instantiate(nullabilitySuffix: .none)),
      ];
    }
    if (sort != .declared || !_testsTypes) return const [];
    final element = (type as InterfaceType).element;
    final numbers = [
      for (final (i, _) in element.typeParameters.indexed)
        _number(i).instantiate(nullabilitySuffix: .none),
    ];
    return [
      for (final t in element.allSupertypes)
        if (!t.isDartCoreObject) substitute(t, element.typeParameters, numbers),
    ];
  }

  /// The type parameter that goes by the number [i].
  TypeParameterElement _number(int i) {
    while (_numbered.length <= i) {
      _numbered.add(freshVariable('\$${_numbered.length}'));
    }
    return _numbered[i];
  }
}

/// An odd number of evenly spread bits.
const _hashFactor = 0x9e3779b97f4a7c1;

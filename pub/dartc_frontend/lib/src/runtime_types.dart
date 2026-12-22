part of '../dartc_frontend.dart';

/// Types as values. Every type that a program names or asks an object for is
/// known when it is compiled, so each is a constant. Only that of a record
/// comes from its fields.
extension on LibraryMir {
  _Class get _typeClass => _objects.own('_RuntimeType', const []);
  _Class get _recordTypeClass => _objects.own('_RecordType', const []);

  _Class _typeClassOf(DartType type) =>
      type.extensionTypeErasure is RecordType && type.nullabilitySuffix == .none
      ? _recordTypeClass
      : _typeClass;

  /// The constant for [type]. Types that are subtypes of each other in their
  /// normal form are equal.
  /// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)
  /// The first [function] of a type tells the order of its named parameters.
  _Word _typeObject(
    DartType type,
    LibraryElement library, [
    ExecutableElement? function,
  ]) {
    if (_isOpen(type)) throw const _OutsideSlice();
    final normal = normalize(type.extensionTypeErasure, library.typeSystem);
    final c = _typeClassOf(type);
    _objects.created.add(c);
    final key = _typeKey(normal);
    if (_runtimeTypes[key] case final known?) return known;
    final fields = c == _recordTypeClass
        ? [
            for (final t in _fieldTypes(normal as RecordType))
              _typeObject(t, library),
          ]
        : null;
    return _runtimeTypes[key] = _address(
      _constants.add(c.tag, [
        if (fields != null)
          _constantList(library.typeProvider.typeType, fields)
        else
          _bits(_runtimeTypes.length * _hashFactor),
        _address(
          _string(
            fields == null
                ? typeText(normal, function)
                : _namesText([
                    for (final f in (normal as RecordType).namedFields) f.name,
                  ]),
          ).symbol,
        ),
      ]),
    );
  }

  /// The names of the last fields of a record, each after a space.
  String _namesText(List<String> names) => names.map((n) => ' $n').join();
}

/// An odd number of evenly spread bits, so the hashes of types differ in every
/// position.
const _hashFactor = 0x9e3779b97f4a7c1;

extension on _Builder {
  /// The object for [type], which is that of [function] if given.
  _Typed _typeValue(DartType type, [ExecutableElement? function]) => _object(
    sources._typeObject(scope.resolve(type), library, function),
    sources._typeClassOf(scope.resolve(type)),
  );

  /// The class of [value] with its type arguments, as Object.runtimeType
  /// gives it.
  _Typed _runtimeType(_Typed value) {
    final kind = value.kind, type = library.typeProvider.typeType;
    if (_coreType(kind) case final core?) return _typeValue(core);
    if (kind == _Value.nullValue) {
      return _typeValue(library.typeProvider.nullType);
    }
    return switch (kind) {
      _Functions(nullable: false, isOpen: true) => _defer(
        (library: 'dartc:functions', name: '${kind.key}.runtimeType'),
        [value],
        sources._typeClass.kind,
        (f, words) =>
            f._runtimeType(words.single.as(_Functions(f._targetsOf(kind)))),
      ),
      _Instances(types: [_, ...], nullable: false) => _defer(
        (library: 'dartc:members', name: '${kind.key}.runtimeType'),
        [value],
        sources._typeClass.kind,
        (f, words) => f._runtimeType(words.single.as(f.objects.whole(kind))),
      ),
      _Functions(targets: []) ||
      _Instances(classes: [], types: []) => _unreachable(),
      _Functions(nullable: false, :final targets) => _selectByTag(
        targets.length,
        () => _define(ClassTag(value.word)),
        (i) => targets[i].tag,
        (lo, hi) => hi == lo + 1
            ? _typeValue(targets[lo].type, targets[lo].element)
            : null,
      ),
      _Instances(:final classes, types: [], nullable: false) => _selectByTag(
        classes.length,
        () => _define(ClassTag(value.word)),
        (i) => classes[i].tag,
        (lo, hi) => hi == lo + 1 ? _typeValue(classes[lo].type) : null,
      ),
      _Record(nullable: false, :final fields, :final names) => _newObject(
        sources._recordTypeClass,
        {
          for (final (i, key) in sources._recordTypeClass.fields.keys.indexed)
            key: i == 0
                ? _filledList('_UnmodifiableList', type, [
                    for (final (i, _) in fields.indexed)
                      _send(
                        _fieldOf(value, i),
                        _message(.getter, 'runtimeType'),
                        const [],
                        type,
                      ),
                  ])
                : _text(sources._namesText(names)),
        },
      ),
      _ => throw const _OutsideSlice(),
    };
  }
}

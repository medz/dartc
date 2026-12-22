part of '../dartc_frontend.dart';

/// Types as values. Every type that a program names or asks an object for is
/// known when it is compiled, so each is a constant.
extension on LibraryMir {
  _Class get _typeClass => _objects.own('_RuntimeType', const []);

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
    final c = _typeClass;
    _objects.created.add(c);
    return _runtimeTypes.putIfAbsent(
      _typeKey(normal),
      () => _address(
        _constants.add(c.tag, [
          _bits(_runtimeTypes.length * _hashFactor),
          _address(_string(typeText(normal, function)).symbol),
        ]),
      ),
    );
  }
}

/// An odd number of evenly spread bits, so the hashes of types differ in every
/// position.
const _hashFactor = 0x9e3779b97f4a7c1;

extension on _Builder {
  /// The object for [type], which is that of [function] if given.
  _Typed _typeValue(DartType type, [ExecutableElement? function]) => _object(
    sources._typeObject(scope.resolve(type), library, function),
    sources._typeClass,
  );

  /// The class of [value] with its type arguments, as Object.runtimeType
  /// gives it.
  _Typed _runtimeType(_Typed value) {
    final kind = value.kind;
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
      _ => throw const _OutsideSlice(),
    };
  }
}

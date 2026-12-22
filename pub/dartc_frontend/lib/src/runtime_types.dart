part of '../dartc_frontend.dart';

/// Types as values. Every type that a program names or asks an object for is
/// known when it is compiled, so each is a constant.
extension on LibraryMir {
  _Class get _typeClass => _objects.own('_RuntimeType', const []);

  /// The constant for [type]. Types that are subtypes of each other in their
  /// normal form are equal.
  /// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)
  _Word _typeObject(DartType type, LibraryElement library) {
    if (_isOpen(type)) throw const _OutsideSlice();
    final normal = normalize(type.extensionTypeErasure, library.typeSystem);
    final c = _typeClass;
    _objects.created.add(c);
    final id = _runtimeTypes.putIfAbsent(
      _typeKey(normal),
      () => _runtimeTypes.length,
    );
    return _address(
      _constants.add(c.tag, [
        _bits(id * _hashFactor),
        _address(_string(normal.getDisplayString()).symbol),
      ]),
    );
  }
}

/// An odd number of evenly spread bits, so the hashes of types differ in every
/// position.
const _hashFactor = 0x9e3779b97f4a7c1;

extension on _Builder {
  _Typed _typeValue(DartType type) => .of(
    sources._typeClass.kind,
    _define(
      ConstantReference(
        sources._typeObject(scope.resolve(type), library).reference!,
      ),
    ),
  );

  /// The class of [value] with its type arguments, as Object.runtimeType
  /// gives it.
  _Typed _runtimeType(_Typed value) {
    final kind = value.kind;
    if (_coreType(kind) case final core?) return _typeValue(core);
    return switch (kind) {
      _Functions(targets: [final t]) => _typeValue(
        t.routine.resolve(t.element.type),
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

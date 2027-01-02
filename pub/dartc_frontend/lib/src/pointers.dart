part of '../dartc_frontend.dart';

/// A pointer of `dart:ffi` as its address. Only what takes any object needs one
/// for it.
final class _Pointer(final InterfaceType type) implements _Kind {
  @override
  List<Lane> get lanes => const [.word];

  @override
  String get key => 'address ${type.key}';

  @override
  bool operator ==(Object other) => other is _Pointer && other.type == type;

  @override
  int get hashCode => type.hashCode;
}

/// Whether objects of [type] can be lanes or pointers, of which each can have
/// several.
bool _isValue(InterfaceElement type) =>
    type.isLanes ||
    _isForeign(type) &&
        const {'Pointer', 'NativeType', 'SizedNativeType'}.contains(type.name);

/// Whether [type] says all of a pointer: no subtype but one with Never for an
/// argument can be there instead.
bool _isWholePointer(DartType type) => _ffi(type, 'Pointer') && _isLeaf(type);

bool _isLeaf(DartType type) =>
    type is NeverType ||
    type is InterfaceType &&
        !type.isNullable &&
        !(_isForeign(type.element) &&
            const {
              'NativeType',
              'SizedNativeType',
              'Struct',
              'Union',
              'Opaque',
              'AbiSpecificInteger',
              'NativeFunction',
            }.contains(type.element.name)) &&
        type.typeArguments.every(_isLeaf);

extension on _Builder {
  /// The address in [value], which can be an object. Every class of pointers
  /// keeps it in the same field. Code for another object can get here, but that
  /// object never does.
  ValueId _addressIn(_Typed value, InterfaceType type) {
    if (value.kind is _Pointer) return value.word;
    final cls = objects.at(type);
    return _readField(_as(value, cls.kind).word, cls.fields.values.single).word;
  }

  /// [value] with an object in place of an address. A variable of any pointer
  /// can hold `nullptr`, which is then a pointer of every type again.
  _Typed _outOfAddress(_Typed value) {
    final kind = value.kind;
    if (kind is! _Pointer) return value;
    final pointer = kind.type.element;
    _Typed of(List<DartType> types) {
      final cls = objects.at(pointer.instantiate(types));
      return _newObject(
        cls,
        {cls.fields.keys.single: _integer(value.word)},
        types,
        false,
      );
    }

    return _choose(
      _define(_isZero(value.word)),
      () => of([model.neverType]),
      () => of(kind.type.typeArguments),
    );
  }
}

part of '../dartc_frontend.dart';

/// A struct, union or array of `dart:ffi` as the words of its object, which
/// nothing has made. Only the libraries and what at once reads or writes a part
/// of one have it so: everywhere else an object has to stay who it is.
final class _View(final _Class cls) implements _Kind {
  @override
  late final List<Lane> lanes = [
    for (final field in cls.fields.values) ...field.kind.lanes,
  ];

  @override
  String get key => 'view of ${cls.type.key}';

  @override
  bool operator ==(Object other) => other is _View && other.cls == cls;

  @override
  int get hashCode => cls.hashCode;
}

/// Whether [type] is that of views of memory and says all of them.
bool _isView(DartType type) =>
    type is InterfaceType &&
    !type.isNullable &&
    !type.isOpen &&
    (_isForeign(type.element)
        ? type.element.name == 'Array'
        : _isCompound(type.element));

extension on _Builder {
  /// Whether this builds code of `dart:ffi`, which keeps no view, so no object
  /// of one has to be made for it.
  bool get _isOfViews => _isForeign(element);

  _Typed _view(
    _Class cls,
    DartType? type,
    _Typed Function(_FieldOf field, _Field place) part,
  ) => _Typed(_View(cls), [
    for (final MapEntry(:key, :value) in cls.fields.entries)
      ..._as(part(key, value), value.kind).lanes,
  ], type);

  _Typed _partOf(_Typed view, String name) {
    var at = 0;
    for (final MapEntry(:key, :value)
        in (view.kind as _View).cls.fields.entries) {
      final kind = value.kind, end = at + kind.lanes.length;
      if (key.field.name == name) {
        return _Typed(kind, view.lanes.sublist(at, end));
      }
      at = end;
    }
    throw const _OutsideSlice();
  }

  /// [value] with its object if it is a view. Without a type it is `this`.
  _Typed _outOfView(_Typed value) {
    final kind = value.kind;
    if (kind is! _View) return value;
    final cls = kind.cls;
    return _newObject(
      cls,
      {
        for (final field in cls.fields.keys)
          field: _partOf(value, field.field.name),
      },
      (scope.resolve(
        value.type ?? _enclosingType,
      ) as InterfaceType).typeArguments,
      false,
    );
  }

  /// Whether this function uses [variable] only to get to the memory of it.
  bool _isOnlyPlace(VariableElement variable) {
    var isPlace = true;
    void see(Node node) {
      final kind = source.kind(node);
      if (kind == .function) {
        // A closure keeps what it has.
        void inside(Node node) {
          if (source.kind(node) == .name && source.meant(node) == variable) {
            isPlace = false;
          }
          eachPart(source.tree, node, inside);
        }

        return inside(node);
      }
      if (kind == .name) {
        if (source.meant(node) == variable) isPlace = false;
      } else if ((kind == .property || kind == .element) &&
          source.kind(source.left(node)) == .name &&
          source.meant(source.left(node)) == variable &&
          _isPlaceIn(source.written(node) ?? source.meant(node))) {
        if (kind == .element) see(source.right(node));
      } else {
        eachPart(source.tree, node, see);
      }
    }

    final body = element.body;
    if (body.isNone) return false;
    see(body);
    return isPlace;
  }

  /// Whether the [section] of a cascade only writes to the memory of a view.
  bool _setsPlace(Node section) {
    final target = source.left(section);
    return source.kind(section).isAssignment &&
        source.kind(target) == .property &&
        source.kind(source.left(target)) == .cascadeTarget &&
        _isPlaceIn(source.written(target));
  }

  /// Whether [member] is a part of a view.
  bool _isPlaceIn(Element? member) =>
      member is ExecutableElement &&
      (_isForeign(member) || member.isExternal || _isExternal(member));
}

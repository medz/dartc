part of '../inference.dart';

/// What the elements of a list, a set or a map have to be, and what they are.
final class _Elements(
  /// The types that are wanted of an element, or of the key and the value.
  final List<TypeId> wanted, {

  /// Whether the elements are entries, or null while that is not known.
  final bool? isMap,

  /// Whether this is known to be a set, so that a literal in it is one too.
  final bool isSet = false,
}) {
  /// The types that were found of elements, and of keys and values.
  final found = <List<TypeId>>[];

  /// The types of the values in other collections, with where these are.
  final spread = <(Node, List<TypeId>)>[];

  /// Whether a dynamic value has elements, which can be of a set or a map.
  bool hasDynamic = false;
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.3/unified-collections/feature-specification.md#L560-L860)
extension on Inference {
  TypeId _list(Node node, TypeId context) =>
      _collection(node, _program.headers.list, context, isMap: false);

  TypeId _setOrMap(Node node, TypeId context) {
    final types = _tree.leftPlace(node), list = _tree.rightPlace(node);
    final isMap = types != .none
        ? _tree.count(types) == 2
        : _isMapIn(context) ?? _isMapBy(list);
    return _collection(node, _classFor(isMap ?? true), context, isMap: isMap);
  }

  ClassId _classFor(bool isMap) => _program.coreClass(isMap ? 'Map' : 'Set');

  /// Whether the wanted type says that a map or that a set is needed.
  bool? _isMapIn(TypeId context) {
    final base = _baseOf(context);
    if (_types.kind(base) != .interface) return null;
    final headers = _program.headers;
    final isMap =
        headers.supertypeOf(base, _program.coreClass('Map')) != TypeId.none;
    final iterable = _program.coreClass('Iterable');
    if (isMap) return true;
    return headers.supertypeOf(base, iterable) == TypeId.none ? null : false;
  }

  /// Whether the elements say that they are those of a map. There is no
  /// answer if all of them come from other collections.
  bool? _isMapBy(Place list) {
    if (_tree.count(list) == 0) return true;
    for (final element in _all(list)) {
      if (_isEntry(element) case final isEntry?) return isEntry;
    }
    return null;
  }

  bool? _isEntry(Node element) {
    switch (_tree.kind(element)) {
      case .mapEntry:
        return true;
      case .spread || .nullSpread:
        return null;
      case .branch:
        final parts = _tree.rightPlace(element);
        final otherwise = _tree.nodeAt(parts, 1);
        return _isEntry(_tree.nodeAt(parts, 0)) ??
            (otherwise.isNone ? null : _isEntry(otherwise));
      case .forLoop || .forIn || .awaitForIn:
        return _isEntry(_tree.rightNode(element));
      default:
        return false;
    }
  }

  TypeId _collection(
    Node node,
    ClassId type,
    TypeId context, {
    required bool? isMap,
  }) {
    final types = _tree.leftPlace(node), list = _all(_tree.rightPlace(node));
    if (types != .none) {
      final written = _reader.readAll(types);
      if (written.length != _program.headers.variablesOf(type).$2) {
        _fail(node, 'wrong number of type arguments');
      }
      final elements = _Elements(written, isMap: isMap);
      for (final element in list) {
        _element(element, elements);
      }
      _requireSpread(elements, written);
      _setArguments(node, written);
      return _types.interface(type, written);
    }
    final (first, count) = _program.headers.variablesOf(type);
    final (own, variables) = _program.renewed(type);
    final constraints = _constraints(own, count);
    if (context != TypeId.unknown) {
      constraints.match(_types.interface(type, variables), context);
    }
    final partial = constraints.solveInPart(List.filled(count, TypeId.unknown));
    final elements = _Elements(
      isMap == null ? const [TypeId.unknown] : partial,
      isMap: isMap,
      isSet: isMap == false && type != _program.headers.list,
    );
    for (final element in list) {
      _element(element, elements);
    }
    if (isMap == null) {
      final isFound = elements.found.any((found) => found.length == 2);
      if (elements.found.isEmpty ||
          elements.found.any((found) => (found.length == 2) != isFound)) {
        _fail(node, 'could be a set or a map');
      }
      return _madeOf(node, _classFor(isFound), elements);
    }
    for (final found in elements.found) {
      for (final (index, type) in found.indexed) {
        constraints.match(type, variables[index]);
      }
    }
    final solution = _allowed(constraints.solve(partial));
    _requireSpread(elements, solution);
    _setArguments(node, solution);
    return _types.interface(type, solution);
  }

  /// The type of a set or a map that has the elements of others only.
  TypeId _madeOf(Node node, ClassId type, _Elements elements) {
    final (_, count) = _program.headers.variablesOf(type);
    final arguments = [
      for (var i = 0; i < count; i++)
        [
          for (final found in elements.found)
            if (found.length == count) found[i],
        ].fold(
          elements.hasDynamic ? TypeId.dynamicType : TypeId.never,
          _algebra.bounds.up,
        ),
    ];
    _setArguments(node, arguments);
    return _types.interface(type, arguments);
  }

  void _element(Node node, _Elements elements) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (_tree.kind(node)) {
      case .mapEntry:
        if (elements.isMap == false) {
          _fail(node, 'an entry can only be in a map');
        }
        final [key, value] = elements.wanted;
        elements.found.add([
          _aloneElement(left, key),
          _aloneElement(right, value),
        ]);
      case .spread || .nullSpread:
        _spread(node, left, elements);
      case .branch:
        _branch(node, (then) => _element(then, elements));
      case .forLoop || .forIn || .awaitForIn:
        _loop(node, (body) => _element(body, elements));
      default:
        if (elements.isMap ?? false) _fail(node, 'expected an entry');
        elements.found.add([_aloneElement(node, elements.wanted.single)]);
    }
  }

  /// The type of an element, a key or a value, which can be left out if it is
  /// null.
  TypeId _aloneElement(Node node, TypeId wanted) {
    if (_tree.kind(node) != .nullAware) return _inferElement(node, wanted);
    final value = _tree.leftNode(node);
    final type = _inferElement(value, _types.nullable(wanted));
    if (type == TypeId.voidType) _fail(value, Inference._noValue);
    return _subtypes.nonNull(type);
  }

  void _spread(Node node, Node value, _Elements elements) {
    final iterable = _program.coreClass('Iterable');
    final map = _program.coreClass('Map'), isMap = elements.isMap;
    final wanted = elements.wanted;
    final tellsNothing = wanted.every((t) => t == TypeId.unknown);
    var context = isMap == null || tellsNothing && !elements.isSet
        ? TypeId.unknown
        : _types.interface(isMap ? map : iterable, wanted);
    if (_tree.kind(node) == .nullSpread) context = _types.nullable(context);
    final own = _use(value, context), type = _subtypes.nonNull(own);
    final isDynamic = _types.kind(type) == .dynamicType;
    if (!isDynamic && own != type && _tree.kind(node) == .spread) {
      _fail(value, 'may be null');
    }
    if (isDynamic || _subtypes.isBottom(type)) {
      if (isMap == null) {
        elements.hasDynamic |= isDynamic;
        return;
      }
      final item = isDynamic ? TypeId.dynamicType : TypeId.never;
      elements.found.add([for (final _ in wanted) item]);
      return;
    }
    final entries = isMap == false ? null : _argumentsAs(type, map);
    final items = isMap == true ? null : _argumentsAs(type, iterable);
    final found = entries ?? items ?? _fail(value, 'cannot spread this');
    elements.found.add(found);
    elements.spread.add((value, found));
  }

  /// Requires that the values from other collections can be in one with
  /// [arguments].
  void _requireSpread(_Elements elements, List<TypeId> arguments) {
    for (final (node, types) in elements.spread) {
      for (final (index, type) in types.indexed) {
        final wanted = arguments[index];
        if (!_subtypes.isSubtype(type, wanted)) _coerced(node, type, wanted);
      }
    }
  }
}

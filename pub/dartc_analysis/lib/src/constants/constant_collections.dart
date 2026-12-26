part of 'constant_expressions.dart';

/// Lists, sets, maps and records.
extension ConstantCollections on ConstantExpressions {
  ConstantId _record(Node node) {
    final list = _tree.leftPlace(node);
    final (:positional, :named) = given(list);
    final names = named.keys.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final values = [...positional, for (final name in names) named[name]!];
    return values.contains(ConstantId.unknown)
        ? .unknown
        : _constants.record(names, values);
  }

  ConstantId _collection(Node node) {
    if (!_isContext) _failFor(node);
    final arguments = [
      for (final type in _body.arguments(node)) _constantType(node, type),
    ];
    final type = _types.classOf(_body.type(node));
    final isMap = type == _program.coreClass('Map');
    final isSet = type == _program.coreClass('Set');
    final items = <ConstantId>[], seen = <ConstantId>{};
    _Items(this, items, isMap: isMap, (place, key) {
      if (key == .unknown || !isMap && !isSet) return;
      if (!_values.hasPrimitiveEquality(key)) {
        _fail(
          place,
          "a constant key or element cannot have its own '==' or 'hashCode'",
        );
      }
      if (!seen.add(key)) {
        _fail(place, 'duplicate element in a constant collection');
      }
    }).addAll(_tree.rightPlace(node));
    if (items.contains(ConstantId.unknown)) return .unknown;
    final kind = isMap
        ? ConstantKind.map
        : isSet
        ? ConstantKind.set
        : ConstantKind.list;
    return _constants.collection(
      kind,
      _types.interface(type, arguments),
      items,
    );
  }
}

/// Collects the elements of a collection.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.3/unified-collections/feature-specification.md#L633-L700)
final class _Items(
  final ConstantExpressions _expressions,
  final List<ConstantId> _items,

  /// Looks at each element or key.
  final void Function(Node place, ConstantId key) _see, {
  required final bool _isMap,
}) {
  Tree get _tree => _expressions._tree;
  Constants get _constants => _expressions._constants;

  void addAll(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      _add(_tree.itemNode(list, i));
    }
  }

  void _add(Node node) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (_tree.kind(node)) {
      case .mapEntry:
        final key = _alone(left), value = _alone(right);
        if (key == .none || value == .none) return;
        _see(node, key);
        _items.addAll([key, value]);
      case .spread || .nullSpread:
        _spread(node, _expressions.valueOf(left));
      case .branch:
        _branch(node, left, _tree.rightPlace(node));
      case .forLoop || .forIn || .awaitForIn:
        _expressions._failFor(node);
      default:
        final value = _alone(node);
        if (value == .none) return;
        _see(node, value);
        _items.add(value);
    }
  }

  /// The value of an element, or none if it is left out because it is null.
  ConstantId _alone(Node node) {
    if (_tree.kind(node) != .nullAware) return _expressions.valueOf(node);
    final value = _expressions.valueOf(_tree.leftNode(node));
    return value == .nullValue ? .none : value;
  }

  void _branch(Node node, Node condition, Place parts) {
    if (_tree.kind(condition) == .caseCondition) _expressions._failFor(node);
    final value = _expressions.valueOf(condition);
    final then = _tree.nodeAt(parts, 0), otherwise = _tree.nodeAt(parts, 1);
    final chosen = value == .trueValue ? then : otherwise;
    final other = value == .trueValue ? otherwise : then;
    if (value != .trueValue && value != .falseValue) {
      _expressions._made(node, value == .unknown ? value : .none);
      _items.add(.unknown);
      _look(then);
      return _look(otherwise);
    }
    _look(other);
    if (!chosen.isNone) _add(chosen);
  }

  /// Requires that an element that is left out is potentially constant.
  void _look(Node node) {
    if (node.isNone) return;
    final expressions = _expressions, around = expressions._isPotential;
    expressions._isPotential = true;
    _Items(expressions, [], (_, _) {}, isMap: _isMap)._add(node);
    expressions._isPotential = around;
  }

  void _spread(Node node, ConstantId value) {
    if (value == .nullValue && _tree.kind(node) == .nullSpread) return;
    final kind = _constants.kind(value);
    final canSpread = _isMap ? kind == .map : kind == .list || kind == .set;
    if (!canSpread) {
      _expressions._made(node, value == .unknown ? value : .none);
      return _items.add(.unknown);
    }
    final items = _constants.itemsOf(value);
    for (var i = 0; i < items.length; i += _isMap ? 2 : 1) {
      _see(node, items[i]);
    }
    _items.addAll(items);
  }
}

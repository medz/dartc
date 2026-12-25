part of '../inference.dart';

/// What patterns declare.
extension on Inference {
  /// The variables that [pattern] declares, with the patterns that do that.
  Map<NameId, Node> _variablesIn(Node pattern) {
    final found = <NameId, Node>{};
    void see(Node node) {
      switch (_tree.kind(node)) {
        case .variablePattern:
          final name = _tree.leftName(node);
          if (name != .wildcard) found[name] = node;
        case .mapPattern || .objectPattern || .listPattern:
          _all(_tree.rightPlace(node)).forEach(see);
        case .recordPattern:
          _all(_tree.leftPlace(node)).forEach(see);
        case .entryPattern || .fieldPattern:
          see(_tree.rightNode(node));
        case .orPattern || .andPattern:
          see(_tree.leftNode(node));
          see(_tree.rightNode(node));
        case .guarded ||
            .castPattern ||
            .nullCheckPattern ||
            .nullAssertPattern:
          see(_tree.leftNode(node));
        case .restPattern when !_tree.leftNode(node).isNone:
          see(_tree.leftNode(node));
        default:
      }
    }

    see(pattern);
    return found;
  }

  /// Whether the variables that two patterns declare are the same to what comes
  /// after them.
  bool _isSame(Node a, Node b) =>
      body.coerced(a) == body.coerced(b) && _isFinal(a) == _isFinal(b);

  bool _isFinal(Node pattern) =>
      _tree.modifiersAt(_tree.rightPlace(pattern), 0).has(.isFinal);

  /// Requires that both sides of a pattern declare the same variables.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L290-L300)
  void _requireSame(Node left, Node right) {
    final own = _variablesIn(left), others = _variablesIn(right);
    for (final MapEntry(key: name, value: node) in own.entries) {
      final other = others.remove(name);
      if (other == null) {
        _fail(right, "This does not declare '${_names.text(name)}', too.");
      }
      if (!_isSame(node, other)) {
        _fail(other, 'The variables with this name are not the same.');
      }
    }
    for (final MapEntry(key: name, value: node) in others.entries) {
      _fail(node, "Only this side declares '${_names.text(name)}'.");
    }
  }

  /// Finds the variables that not all [heads] of the same statements declare in
  /// the same way. The statements can not use them.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2358-L2440)
  void _shareVariables(List<Node> heads) {
    if (heads.length < 2) return;
    final all = [
      for (final head in heads)
        _tree.kind(head) == .caseHead
            ? _variablesIn(_tree.leftNode(head))
            : const <NameId, Node>{},
    ];
    for (final own in all) {
      for (final MapEntry(key: name, value: node) in own.entries) {
        final isShared = all.every((other) {
          final same = other[name];
          return same != null && _isSame(node, same);
        });
        if (!isShared) _unshared.add(_locals.meaning(node));
      }
    }
  }

  bool _isRefutable(Node pattern) => switch (_tree.kind(pattern)) {
    .orPattern || .nullCheckPattern || .constantPattern => true,
    .equalPattern || .notEqualPattern => true,
    .lessPattern || .lessEqualPattern => true,
    .greaterPattern || .greaterEqualPattern => true,
    _ => false,
  };

  /// The type of a variable in a pattern that is [written] there. A value that
  /// has to match is made one of that type as in a declaration.
  TypeId _requireVariable(Node pattern, _Matched value, TypeId written) {
    if (!value.isCertain) return _require(pattern, value, written);
    final own = _coerce(pattern, _typeOf(value), written);
    return _subtypes.isSubtype(own, written) ? own : written;
  }
}

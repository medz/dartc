part of '../parser.dart';

/// The names that every object has as members.
final _ofObjects = {'hashCode', 'runtimeType', 'noSuchMethod', 'toString'};

extension on Parser {
  /// Requires that the fields of a record in [list], which start with those
  /// that have a position, have names that they can have. Those with a position
  /// have one only in a type.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L206-L224)
  void _checkFields(Place list, {required bool isType}) {
    final names = <NameId>{}, count = _tree.count(list);
    var positional = 0;
    for (var i = 0; i < count; i++) {
      if (!_isNamed(_tree.itemNode(list, i), isType: isType)) positional++;
    }
    var position = 0;
    for (var i = 0; i < count; i++) {
      final node = _tree.itemNode(list, i);
      final isNamed = _isNamed(node, isType: isType);
      if (!isNamed) position++;
      if (!isNamed && !isType) continue;
      final name = _tree.leftName(node);
      if (name == .none || !isNamed && name == .wildcard) continue;
      final text = _names.text(name);
      final isTaken =
          text.startsWith(r'$') &&
          [for (var i = 1; i <= positional; i++) '\$$i'].contains(text) &&
          (isNamed || text != '\$$position');
      if (_ofObjects.contains(text) || _names.isPrivate(name) || isTaken) {
        _fail("No field can have the name '$text' here.", _tree.start(node));
      }
      if (!names.add(name)) {
        _fail('This name is already here.', _tree.start(node));
      }
    }
  }

  bool _isNamed(Node node, {required bool isType}) => isType
      ? ParameterParts(_tree.rightPlace(node)).modifiers(_tree).has(.named)
      : _tree.kind(node) == .named;
}

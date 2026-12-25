import 'package:dartc_syntax/dartc_syntax.dart';

import '../ids.dart';
import '../libraries.dart';
import '../typed_body.dart';
import 'constant_expressions.dart';
import 'constant_values.dart';

/// Does what the constant constructor [_id] of [_type] does, for an instance
/// with these [_fields].
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4520-L4626)
final class ConstructorRun(
  final ConstantValues _values,
  final TypeId _type,
  final DeclarationId _id,
  final Map<DeclarationId, ConstantId> _fields,
) {
  late final SourceFile _file = _values.program.declarations.fileOf(_id);
  Tree get _tree => _file.tree;
  late final Node _node = _values.program.declarations.nodeOf(_id);
  late final _parts = ConstructorParts(_tree.rightPlace(_node));
  late final TypedBody _body = _values.bodyOf(_id);
  late final _expressions = ConstantExpressions(
    _values,
    _id,
    _body,
    type: _type,
  );

  /// The values of the parameters by their nodes.
  final _parameters = <Node, ConstantId>{};

  /// What the parameters with `super.` are given on.
  final Given _above = (positional: [], named: {});

  List<Node> _all(Place list) => [
    for (var i = 0; i < _tree.count(list); i++) _tree.itemNode(list, i),
  ];

  void run(Given given) {
    _bind(given);
    final initializers = [
      ..._all(_parts.initializers(_tree)),
      if (_parts.modifiers(_tree).has(.primary))
        for (final other in _bodies) ..._all(_tree.leftPlace(other)),
    ];
    for (final node in initializers) {
      if (_tree.kind(node) != .thisInitializer) continue;
      return _values.run(
        _type,
        _body.meaning(node).declaration,
        _givenBy(node),
        _fields,
      );
    }
    _values.initialize(_type, _fields, _parameters);
    var above = _values.hasAbove(_type)
        ? _values.unnamedAbove(_type)
        : DeclarationId.none;
    var toAbove = _above;
    for (final node in initializers) {
      switch (_tree.kind(node)) {
        case .fieldInitializer:
          _setField(
            _tree.leftName(node),
            _expressions.valueOf(_tree.rightNode(node)),
          );
        case .asserting:
          _expressions.assertion(node);
        case .superInitializer:
          above = _body.meaning(node).declaration;
          final written = _givenBy(node);
          toAbove = (
            positional: [..._above.positional, ...written.positional],
            named: {..._above.named, ...written.named},
          );
        default:
          break;
      }
    }
    if (_values.hasAbove(_type)) {
      _values.run(_values.above(_type), above, toAbove, _fields);
    }
  }

  Iterable<Node> get _bodies {
    final declarations = _values.program.declarations;
    final node = declarations.nodeOf(declarations.ownerOf(_id));
    return ClassParts(_tree.rightPlace(node)).primaryBodies(_tree);
  }

  Given _givenBy(Node node) =>
      _expressions.given(Arguments(_tree.rightPlace(node)).values(_tree));

  void _bind(Given given) {
    final reader = _values.program.headers.readerOf(_id);
    var position = 0;
    for (final node in _all(_parts.parameters(_tree))) {
      final parts = ParameterParts(_tree.rightPlace(node));
      final modifiers = parts.modifiers(_tree),
          byDefault = parts.byDefault(_tree);
      final name = reader.argumentName(_tree.leftName(node), modifiers);
      final isNamed = modifiers.has(.named);
      final own = isNamed
          ? given.named[name]
          : position < given.positional.length
          ? given.positional[position]
          : null;
      if (!isNamed) position++;
      // Where nothing is given, the constructor above knows its own default.
      final isAbove = modifiers.has(.isSuper);
      if (own == null && isAbove && byDefault.isNone) continue;
      final value =
          own ??
          (byDefault.isNone
              ? ConstantId.nullValue
              : _expressions.inContext(byDefault));
      _parameters[node] = value;
      _expressions.locals[_body.meaning(node).local] = value;
      if (isAbove) {
        isNamed ? _above.named[name] = value : _above.positional.add(value);
      } else if (modifiers.has(.isThis)) {
        _setField(_tree.leftName(node), value);
      } else if (_parts.modifiers(_tree).has(.primary)) {
        _setDeclared(node, value);
      }
    }
  }

  void _setField(NameId name, ConstantId value) {
    final declarations = _values.program.declarations;
    final key = declarations.keyOf(name, declarations.libraryOf(_id), .get);
    _fields[declarations.find(declarations.ownerOf(_id), key)] = value;
  }

  /// Sets the field that a [parameter] in the header of a class declares.
  void _setDeclared(Node parameter, ConstantId value) {
    final declarations = _values.program.declarations;
    for (final id in declarations.inside(declarations.ownerOf(_id))) {
      if (declarations.kind(id) == .variable &&
          declarations.nodeOf(id) == parameter) {
        _fields[id] = value;
      }
    }
  }
}

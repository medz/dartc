import 'package:dartc_syntax/dartc_syntax.dart';

import '../ids.dart';
import '../libraries.dart';
import '../typed_body.dart';
import 'constant_expressions.dart';
import 'constant_values.dart';

/// Does what the constant constructor [_id] of [_type] does, for an instance
/// with these [_fields].
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4522-L4628)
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

  late final _initializers = [
    ..._all(_parts.initializers(_tree)),
    if (_parts.modifiers(_tree).has(.primary))
      for (final other in _bodies) ..._all(_tree.leftPlace(other)),
  ];

  /// The constructor that this one calls for the class above, if any does.
  late final DeclarationId _constructorAbove = () {
    for (final node in _initializers) {
      if (_tree.kind(node) == .superInitializer) {
        return _body.meaning(node).declaration;
      }
    }
    return _values.hasAbove(_type)
        ? _values.unnamedAbove(_type)
        : DeclarationId.none;
  }();

  void run(Given given) {
    _bind(given);
    for (final node in _initializers) {
      if (_tree.kind(node) != .thisInitializer) continue;
      return _values.run(
        _type,
        _body.meaning(node).declaration,
        _givenBy(node),
        _fields,
      );
    }
    _values.initialize(_type, _fields, _parameters);
    var toAbove = _above;
    for (final node in _initializers) {
      switch (_tree.kind(node)) {
        case .fieldInitializer:
          _setField(
            _tree.leftName(node),
            _expressions.valueOf(_tree.rightNode(node)),
          );
        case .asserting:
          _expressions.assertion(node);
        case .superInitializer:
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
      _values.run(_values.above(_type), _constructorAbove, toAbove, _fields);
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
      final modifiers = _modifiersOf(node);
      final name = reader.argumentName(_tree.leftName(node), modifiers);
      final isNamed = modifiers.has(.named);
      final own = isNamed
          ? given.named[name]
          : position < given.positional.length
          ? given.positional[position]
          : null;
      if (!isNamed) position++;
      final isAbove = modifiers.has(.isSuper);
      final value = own ?? _defaultOf(node);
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

  Modifiers _modifiersOf(Node parameter) =>
      ParameterParts(_tree.rightPlace(parameter)).modifiers(_tree);

  /// Checks the values that parameters have from the constructor above.
  void checkDefaults() {
    for (final node in _all(_parts.parameters(_tree))) {
      final modifiers = _modifiersOf(node);
      if (modifiers.has(.isSuper) && _isOptional(modifiers)) _defaultOf(node);
    }
  }

  static bool _isOptional(Modifiers modifiers) =>
      modifiers.has(Modifiers.named | .optional) && !modifiers.has(.isRequired);

  /// The value of the [parameter] where nothing is given for it. One with
  /// `super.` can have it from the constructor above.
  ConstantId _defaultOf(Node parameter) {
    final byDefault = ParameterParts(_tree.rightPlace(parameter))
        .byDefault(_tree);
    if (!byDefault.isNone) return _expressions.inContext(byDefault);
    final above = _constructorAbove;
    if (!_modifiersOf(parameter).has(.isSuper) || above == .none) {
      return .nullValue;
    }
    var type = _values.above(_type);
    // A class that applies mixins has the constructors of the one above.
    final owner = _values.program.declarations.ownerOf(above);
    while (_values.program.types.classOf(type) != owner) {
      type = _values.above(type);
    }
    final run = ConstructorRun(_values, type, above, const {});
    final isNamed = _modifiersOf(parameter).has(.named);
    final name = _tree.leftName(parameter);
    final reader = _values.program.headers.readerOf(above);
    var position = [
      for (final node in _all(_parts.parameters(_tree)))
        if (_modifiersOf(node) case final other
            when other.has(.isSuper) && !other.has(.named))
          node,
    ].indexOf(parameter);
    for (final node in run._all(run._parts.parameters(run._tree))) {
      final other = run._modifiersOf(node);
      final isIt = other.has(.named)
          ? isNamed &&
                reader.argumentName(run._tree.leftName(node), other) == name
          : !isNamed && position-- == 0;
      if (isIt) {
        final value = _isOptional(other)
            ? run._defaultOf(node)
            : ConstantId.nullValue;
        return _expressions.inherited(parameter, value);
      }
    }
    return .nullValue;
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

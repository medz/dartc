import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';

/// Declares everything in [libraries].
Declarations declare(Names names, Libraries libraries) {
  final declarations = Declarations(names, libraries.all);
  for (final library in libraries.all) {
    final id = library.id = declarations.add(
      .library,
      .none,
      library: library.index,
    );
    for (final (index, file) in library.files.indexed) {
      _Declaring(declarations, library, index, file.tree).unit(file.unit);
    }
    if (library == libraries.core) {
      for (final name in const ['dynamic', 'Never']) {
        final type = declarations.add(
          .alias,
          id,
          library: library.index,
          name: names.add(name),
        );
        declarations.enter(type, .get);
      }
    }
    declarations.end(id);
  }
  return declarations;
}

final class _Declaring(
  final Declarations _declarations,
  final Library _library,
  final int _file,
  final Tree _tree,
) {
  void unit(Node unit) => _all(_tree.rightPlace(unit), _library.id);

  void _all(Place list, DeclarationId owner) {
    for (var i = 0; i < _tree.count(list); i++) {
      _declare(_tree.itemNode(list, i), owner);
    }
  }

  DeclarationId _add(
    DeclarationKind kind,
    DeclarationId owner,
    Node node, {
    NameId? name,
    Node type = .none,
    Modifiers modifiers = .none,
  }) => _declarations.add(
    kind,
    owner,
    library: _library.index,
    file: _file,
    name: name ?? _tree.leftName(node),
    node: node,
    type: type,
    modifiers: modifiers,
  );

  void _declare(Node node, DeclarationId owner) {
    switch (_tree.kind(node)) {
      case .classLike:
        _class(.classLike, node, owner);
      case .mixin:
        _class(.mixin, node, owner);
      case .enumeration:
        _class(.enumeration, node, owner);
      case .extensionType:
        _class(.extensionType, node, owner);
      case .extension:
        _class(.extension, node, owner);
      case .alias:
        _enter(_add(.alias, owner, node), .get);
      case .function:
        final modifiers = FunctionParts(_tree.rightPlace(node))
            .modifiers(_tree);
        final id = _add(.function, owner, node, modifiers: modifiers);
        _enter(id, modifiers.has(.setter) ? .set : .get);
      case .constructor:
        _constructor(node, owner);
      case .variables:
        _variables(node, owner);
      default:
        break;
    }
  }

  void _enter(DeclarationId id, Slot slot) {
    if (_declarations.name(id) != .none) _declarations.enter(id, slot);
  }

  void _class(DeclarationKind kind, Node node, DeclarationId owner) {
    final parts = ClassParts(_tree.rightPlace(node));
    final id = _add(kind, owner, node, modifiers: parts.modifiers(_tree));
    _enter(id, .get);
    final constants = parts.constants(_tree), primary = parts.primary(_tree);
    for (var i = 0; i < _tree.count(constants); i++) {
      final constant = _tree.itemNode(constants, i);
      final isStatic = Modifiers.static | .isConst;
      _enter(_add(.constant, id, constant, modifiers: isStatic), .get);
    }
    if (kind == .enumeration) {
      final name = _declarations.valuesName;
      _enter(_add(.enumValues, id, node, name: name, modifiers: .static), .get);
    }
    if (!primary.isNone) {
      _constructor(primary, id);
      _fieldsOf(primary, id, isExtensionType: kind == .extensionType);
    }
    _all(parts.members(_tree), id);
    _declarations.end(id);
  }

  void _constructor(Node node, DeclarationId owner) {
    final modifiers = ConstructorParts(_tree.rightPlace(node)).modifiers(_tree);
    _enter(_add(.constructor, owner, node, modifiers: modifiers), .create);
  }

  /// The parameters in the header of a class that declare fields, too.
  void _fieldsOf(
    Node primary,
    DeclarationId owner, {
    required bool isExtensionType,
  }) {
    final list = ConstructorParts(_tree.rightPlace(primary)).parameters(_tree);
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      final modifiers = ParameterParts(_tree.rightPlace(node)).modifiers(_tree);
      if (isExtensionType) {
        _field(node, owner, modifiers | .isFinal);
      } else if (modifiers.has(Modifiers.isFinal | .isVar)) {
        _field(node, owner, modifiers);
      }
    }
  }

  void _field(Node node, DeclarationId owner, Modifiers modifiers) {
    final type = ParameterParts(_tree.rightPlace(node)).type(_tree);
    final id = _add(.variable, owner, node, type: type, modifiers: modifiers);
    _enter(id, .get);
    if (!modifiers.has(.isFinal)) _enter(id, .set);
  }

  void _variables(Node node, DeclarationId owner) {
    final modifiers = _tree.modifiersAt(_tree.leftPlace(node), 0);
    final type = _tree.nodeAt(_tree.leftPlace(node), 1);
    final list = _tree.rightPlace(node);
    for (var i = 0; i < _tree.count(list); i++) {
      final variable = _tree.itemNode(list, i);
      final id = _add(
        .variable,
        owner,
        variable,
        type: type,
        modifiers: modifiers,
      );
      _enter(id, .get);
      final isSet =
          !modifiers.has(Modifiers.isFinal | .isConst) ||
          modifiers.has(.late) &&
              modifiers.has(.isFinal) &&
              _tree.right(variable) == 0;
      if (isSet) _enter(id, .set);
    }
  }
}

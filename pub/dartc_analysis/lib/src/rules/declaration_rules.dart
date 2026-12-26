import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../libraries.dart';
import '../program.dart';
import 'body_rules.dart';
import 'constructor_source.dart';
import 'written_types.dart';

/// Finds declarations that can not be where they are, or not with their words,
/// parameters or bodies.
final class DeclarationRules(final Program _program) {
  Declarations get _declarations => _program.declarations;
  Headers get _headers => _program.headers;

  late final _types = WrittenTypes(_program);
  final _bodies = <SourceFile, BodyRules>{};
  BodyRules _bodyOf(SourceFile file) =>
      _bodies[file] ??= BodyRules(_program.names, file);

  void check(DeclarationId id) {
    final kind = _declarations.kind(id), file = _declarations.fileOf(id);
    final node = _declarations.nodeOf(id), tree = file.tree;
    final parts = tree.rightPlace(node), body = _bodyOf(file);
    if (_isInLibrary(id)) _checkInLibrary(id);
    if (!node.isNone) _types.check(id);
    switch (kind) {
      case .function:
        _checkFunction(id, FunctionParts(parts), body);
      case .constructor:
        _checkConstructor(ConstructorSource(_program, id), body);
      case .variable:
        _checkVariable(id, body);
      case .constant:
        body.check(node, const Around());
      case .alias when !node.isNone:
        body.checkTypeParameters(tree.placeAt(parts, 0));
        body.check(tree.nodeAt(parts, 1), const Around());
      default:
        if (kind.hasMembers) {
          final source = ClassParts(parts);
          body.checkTypeParameters(source.typeParameters(tree));
        }
    }
  }

  bool _isInLibrary(DeclarationId id) =>
      _declarations.kind(_declarations.ownerOf(id)) == .library;

  /// The kind of what [id] is in.
  DeclarationKind _around(DeclarationId id) =>
      _declarations.kind(_declarations.ownerOf(id));

  bool _isOfInstances(DeclarationId id) => !_declarations.isStatic(id);

  void _checkInLibrary(DeclarationId id) {
    final modifiers = _declarations.modifiers(id);
    if (_declarations.kind(id).hasBody &&
        modifiers.has(Modifiers.static | .abstract | .covariant)) {
      _declarations.fail(id, 'modifier is only allowed in a class');
    }
    final library = _declarations.libraryOf(id);
    final name = _program.names.text(_declarations.name(id));
    if (name == 'Function' &&
        library != _program.libraries.core &&
        (_declarations.kind(id).hasMembers ||
            _declarations.kind(id) == .alias)) {
      _declarations.fail(id, "'Function' cannot name a type");
    }
    if (_isMain(id) && _declarations.kind(id) != .function) {
      _declarations.fail(id, "'main' must be a function");
    }
  }

  // Functions.

  Around _inside(DeclarationId id, Modifiers modifiers, {bool? hasThis}) {
    final kind = _around(id), has = hasThis ?? _isOfInstances(id);
    return Around(
      modifiers: modifiers,
      hasThis: has,
      hasSuper: has && kind.isClass && kind != .extensionType,
      isInstance: _isOfInstances(id) && kind.isClass && kind != .extensionType,
      isConstructor:
          _declarations.kind(id) == .constructor && !modifiers.has(.factory),
    );
  }

  void _checkFunction(DeclarationId id, FunctionParts parts, BodyRules rules) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final modifiers = _declarations.modifiers(id), body = parts.body(tree);
    final around = _inside(id, modifiers);
    final hasBody = tree.kind(body) != .noBody;
    if (hasBody && modifiers.has(.external)) {
      _declarations.fail(id, 'an external function cannot have a body');
    }
    final canBeAbstract =
        _isOfInstances(id) &&
        _around(id) != .extension &&
        _around(id) != .extensionType;
    if (!hasBody && !modifiers.has(.external) && !canBeAbstract) {
      _declarations.fail(id, 'missing function body');
    }
    rules
      ..checkTypeParameters(parts.typeParameters(tree))
      ..checkParameters(parts.parameters(tree), around)
      ..checkParts(_declarations.nodeOf(id), around);
    if (modifiers.has(.setter)) {
      if (modifiers.has(Modifiers.isAsync | .generator)) {
        file.failAt(body, 'a setter cannot be async or a generator');
      }
      _requireVoid(id, parts);
    }
    if (modifiers.has(.operator)) _checkOperator(id, parts);
    if (_isMain(id)) _checkMain(id, parts);
  }

  void _requireVoid(DeclarationId id, FunctionParts parts) {
    final tree = _declarations.fileOf(id).tree, result = parts.result(tree);
    if (result.isNone) return;
    if (_headers.readerOf(id).read(result) == TypeId.voidType) return;
    _declarations.fail(id, 'return type must be void');
  }

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3279-L3338)
  void _checkOperator(DeclarationId id, FunctionParts parts) {
    final tree = _declarations.fileOf(id).tree, list = parts.parameters(tree);
    final name = _declarations.name(id), count = tree.count(list);
    final wanted = switch (name) {
      .indexSet => 2,
      .negate => 0,
      _ => _program.names.text(name) == '~' ? 0 : 1,
    };
    if (count != wanted) {
      _declarations.fail(
        id,
        'operator needs $wanted ${wanted == 1 ? 'parameter' : 'parameters'}',
      );
    }
    for (var i = 0; i < count; i++) {
      final node = tree.itemNode(list, i);
      final modifiers = ParameterParts(tree.rightPlace(node)).modifiers(tree);
      if (modifiers.has(Modifiers.optional | .named)) {
        _declarations.fail(id, 'operator parameters must be required');
      }
    }
    if (name == .indexSet) _requireVoid(id, parts);
  }

  bool _isMain(DeclarationId id) =>
      _isInLibrary(id) &&
      _declarations.libraryOf(id) == _program.libraries.root &&
      _program.names.text(_declarations.name(id)) == 'main';

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20950-L21050)
  void _checkMain(DeclarationId id, FunctionParts parts) {
    if (!_declarations.isMethod(id)) {
      _declarations.fail(id, "'main' must be a function");
    }
    final shape = _program.types.shapeOf(_program.members.typeOf(id));
    if (shape.required > 2) {
      _declarations.fail(id, "'main' cannot require more than 2 parameters");
    }
    for (var i = 0; i < shape.namedCount; i++) {
      if (shape.named(i).isRequired) {
        _declarations.fail(id, "'main' cannot require named parameters");
      }
    }
    if (shape.positionalCount == 0) return;
    final given = _headers.typeOf(_headers.list, [
      _program.types.interface(_program.coreClass('String')),
    ]);
    if (!_program.algebra.subtypes.isSubtype(given, shape.positional(0))) {
      _declarations.fail(
        id,
        "first parameter of 'main' must accept List<String>",
      );
    }
  }

  void _checkConstructor(ConstructorSource own, BodyRules rules) {
    final tree = own.tree, isGenerative = own.isGenerative;
    final outside = Around(modifiers: own.modifiers);
    final isPrimary = own.modifiers.has(.primary);
    final list = ConstructorParts(tree.rightPlace(_declarations.nodeOf(own.id)))
        .parameters(tree);
    rules.checkParameters(
      list,
      Around(setsFields: true, declaresFields: isPrimary),
    );
    for (final node in [...own.parameters, ...own.initializers]) {
      rules.check(node, outside);
    }
    final inside = _inside(own.id, own.modifiers, hasThis: isGenerative);
    for (final body in own.bodies) {
      rules.check(body, inside);
    }
  }

  // Variables.

  void _checkVariable(DeclarationId id, BodyRules rules) {
    final tree = _declarations.fileOf(id).tree;
    final node = _declarations.nodeOf(id);
    if (tree.kind(node) != .variable) return;
    final modifiers = _declarations.modifiers(id);
    final isLate = modifiers.has(.late), value = tree.rightNode(node);
    final isOfInstances = _isOfInstances(id);
    final hasThis = isLate && isOfInstances;
    rules.check(value, _inside(id, .none, hasThis: hasThis));
    if (isOfInstances) {
      if (modifiers.has(.isConst)) {
        _declarations.fail(id, 'a const field must be static');
      }
      final isInExtension =
          _around(id) == .extension || _around(id) == .extensionType;
      if (isInExtension && !modifiers.has(.external)) {
        _declarations.fail(id, 'instance fields are not allowed here');
      }
      return;
    }
    if (!value.isNone || modifiers.has(Modifiers.late | .external)) return;
    final type = _program.members.typeOf(id);
    if (modifiers.has(.isFinal) ||
        !_program.algebra.subtypes.isNullable(type)) {
      _declarations.fail(id, 'variable needs an initial value');
    }
  }
}

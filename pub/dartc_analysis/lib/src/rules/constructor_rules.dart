import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../ids.dart';
import '../inference.dart';
import '../program.dart';
import '../typed_body.dart';
import '../types.dart';
import 'constructor_source.dart';

/// Finds constructors that can not be, and variables of instances that no
/// constructor sets.
final class ConstructorRules(final Program _program) {
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;

  /// Checks a class without a constructor that sets its fields.
  void checkClass(ClassId id) {
    final isMade = _declarations
        .inside(id)
        .any(
          (id) =>
              _declarations.kind(id) == .constructor &&
              !_modifiersOf(id).has(.factory),
        );
    if (!isMade) _checkSet(id, id, const {});
    if (_declarations
        .inside(id)
        .every((id) => _declarations.kind(id) != .constructor)) {
      _checkAbove(id);
    }
    final file = _declarations.fileOf(id), tree = file.tree;
    final parts = ClassParts(tree.rightPlace(_declarations.nodeOf(id)));
    final bodies = parts.primaryBodies(tree);
    if (bodies.length > 1 || bodies.isNotEmpty && parts.primary(tree).isNone) {
      file.failAt(bodies.last, 'no primary constructor for this body');
    }
  }

  /// Checks that the class [id], which has no constructor, can call the one
  /// above that has no name.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4028-L4040)
  void _checkAbove(ClassId id) {
    if (_declarations.kind(id) != .classLike ||
        id == _program.headers.object ||
        _modifiersOf(id).has(.application)) {
      return;
    }
    final type = _types.classOf(_program.headers.superclassOf(id));
    final library = _declarations.libraryOf(id);
    final above = _program.members.constructorOf(type, .unnamed, library);
    final shape = _program.members.constructorType(type, .unnamed, library);
    final canCall =
        shape != TypeId.none &&
        !(_declarations.kind(above) == .constructor &&
            _modifiersOf(above).has(.factory)) &&
        _needsNothing(_types.shapeOf(shape));
    if (!canCall) {
      _declarations.fail(
        id,
        'superclass has no constructor without arguments, so this class needs a constructor',
      );
    }
  }

  bool _needsNothing(FunctionShape shape) {
    for (var i = 0; i < shape.namedCount; i++) {
      if (shape.named(i).isRequired) return false;
    }
    return shape.required == 0;
  }

  void check(DeclarationId id) {
    final owner = ClassId(_declarations.ownerOf(id).index);
    if (_declarations.kind(owner) == .mixin) {
      _declarations.fail(id, 'a mixin cannot have constructors');
    }
    if (_declarations.kind(owner) == .extension) {
      _declarations.fail(id, 'an extension cannot have constructors');
    }
    final own = ConstructorSource(_program, id);
    if (_declarations.kind(owner) == .enumeration &&
        own.isGenerative &&
        !own.modifiers.has(.isConst) &&
        !own.file.tree.version.hasPrimaryConstructors) {
      _declarations.fail(id, 'an enum constructor must be const');
    }
    _checkBody(own);
    _checkParameters(own);
    final initialized = own.isGenerative && own.forwarded.isNone
        ? _initialized(own, owner)
        : null;
    if (initialized != null) {
      _checkHeader(own, owner);
      _checkSuper(own, owner);
      if (!own.modifiers.has(.external)) {
        _checkSet(owner, id, initialized);
      }
    } else if (!own.forwarded.isNone) {
      _checkForwarded(own, owner);
    }
    if (_program.members.isConstant(id)) _checkConst(own, owner);
  }

  Modifiers _modifiersOf(DeclarationId id) => _declarations.modifiers(id);

  // Parts.

  void _checkBody(ConstructorSource own) {
    final modifiers = own.modifiers, tree = own.tree;
    for (final body in own.bodies) {
      final kind = tree.kind(body);
      if (modifiers.has(Modifiers.isAsync | .generator)) {
        own.file.failAt(body, 'a constructor cannot be async or a generator');
      }
      if (own.isGenerative && kind == .expressionBody) {
        own.file.failAt(body, 'a constructor cannot return a value');
      }
    }
    if (modifiers.has(.external)) {
      if (own.bodies.isNotEmpty ||
          own.initializers.isNotEmpty ||
          !own.target.isNone) {
        _declarations.fail(
          own.id,
          'an external constructor cannot have a body',
        );
      }
    } else if (modifiers.has(.factory) &&
        own.target.isNone &&
        own.bodies.isEmpty) {
      _declarations.fail(own.id, 'a factory must return a value');
    }
    if (own.bodies.isEmpty) return;
    if (modifiers.has(.isConst)) {
      own.file.failAt(
        own.bodies.first,
        'a const constructor cannot have a body',
      );
    }
    if (!own.forwarded.isNone) {
      own.file.failAt(
        own.bodies.first,
        'a redirecting constructor cannot have other initializers',
      );
    }
  }

  void _checkParameters(ConstructorSource own) {
    final tree = own.tree;
    final sets =
        own.isGenerative &&
        own.forwarded.isNone &&
        !own.modifiers.has(.external);
    for (final node in own.parameters) {
      final parts = ParameterParts(tree.rightPlace(node));
      final modifiers = parts.modifiers(tree);
      if (!sets && modifiers.has(Modifiers.isThis | .isSuper)) {
        own.file.failAt(
          node,
          "a redirecting constructor or a factory cannot have 'this' or 'super' parameters",
        );
      }
      if (!own.target.isNone && !parts.byDefault(tree).isNone) {
        own.file.failAt(
          node,
          'a redirecting factory cannot have default values',
        );
      }
    }
  }

  /// The fields that the constructor [own] sets.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4343-L4426)
  Set<DeclarationId> _initialized(ConstructorSource own, ClassId owner) {
    final tree = own.tree, fields = <DeclarationId>{};
    final isPrimary = own.modifiers.has(.primary);
    void add(Node node) {
      final field = _fieldOf(owner, tree.leftName(node), own.id);
      if (field == .none) {
        own.file.failAt(node, 'class has no such field');
      }
      final modifiers = _modifiersOf(field);
      if (modifiers.has(Modifiers.abstract | .external | .isConst)) {
        own.file.failAt(node, 'field cannot be initialized here');
      }
      final hasValue = _hasValue(field);
      if (hasValue && (isPrimary || modifiers.has(.isFinal))) {
        own.file.failAt(node, 'field is already initialized');
      }
      if (!fields.add(field)) {
        own.file.failAt(node, 'field is already initialized');
      }
    }

    for (final node in own.parameters) {
      final parts = ParameterParts(tree.rightPlace(node));
      final modifiers = parts.modifiers(tree);
      if (modifiers.has(.isThis)) {
        add(node);
        _checkType(own, node, _fieldOf(owner, tree.leftName(node), own.id));
      } else if (isPrimary) {
        final field = _fieldOf(owner, tree.leftName(node), own.id);
        if (field != .none && _declarations.nodeOf(field) == node) {
          fields.add(field);
        }
      }
    }
    for (final node in own.initializers) {
      if (tree.kind(node) == .fieldInitializer) add(node);
    }
    return fields;
  }

  /// Checks that what the parameter [node] gets is a value for the [field].
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4180-L4210)
  void _checkType(ConstructorSource own, Node node, DeclarationId field) {
    final written = ParameterParts(own.tree.rightPlace(node)).type(own.tree);
    if (written.isNone) return;
    final type = _program.headers.readerOf(own.id).read(written);
    final wanted = _program.members.typeOf(field);
    if (_program.algebra.subtypes.isSubtype(type, wanted)) return;
    own.file.failAt(node, 'parameter type does not match the field');
  }

  DeclarationId _fieldOf(ClassId owner, NameId name, DeclarationId from) {
    final library = _declarations.libraryOf(from);
    final id = _declarations.find(
      owner,
      _declarations.keyOf(name, library, .get),
    );
    final isField =
        _declarations.kind(id) == .variable && !_declarations.isStatic(id);
    return isField ? id : .none;
  }

  bool _hasValue(DeclarationId field) {
    final tree = _declarations.fileOf(field).tree;
    final node = _declarations.nodeOf(field);
    return tree.kind(node) == .variable && !tree.rightNode(node).isNone;
  }

  /// Fails at [at] if a field of [owner] needs a value and is not in [set].
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L559-L572)
  void _checkSet(ClassId owner, DeclarationId at, Set<DeclarationId> set) {
    final gives = Modifiers.late | .abstract | .external;
    for (final id in _declarations.inside(owner)) {
      if (_declarations.kind(id) != .variable || _declarations.isStatic(id)) {
        continue;
      }
      final modifiers = _modifiersOf(id);
      if (modifiers.has(gives) || set.contains(id) || _hasValue(id)) continue;
      final subtypes = _program.algebra.subtypes;
      if (!modifiers.has(.isFinal) &&
          subtypes.isNullable(_program.members.typeOf(id))) {
        continue;
      }
      final name = _program.names.text(_declarations.name(id));
      _declarations.fail(
        at == owner ? id : at,
        "final field '$name' is not initialized",
      );
    }
  }

  /// Checks that a constructor calls the one in the header, if there is one.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L796-L803)
  void _checkHeader(ConstructorSource own, ClassId owner) {
    if (own.modifiers.has(.primary)) return;
    if (_declarations.kind(owner) == .extensionType) return;
    final hasOne = _declarations
        .inside(owner)
        .any((id) => _modifiersOf(id).has(.primary));
    if (!hasOne) return;
    _declarations.fail(own.id, 'must redirect to the primary constructor');
  }

  void _checkSuper(ConstructorSource own, ClassId owner) {
    final tree = own.tree, kind = _declarations.kind(owner);
    for (final (index, node) in own.initializers.indexed) {
      if (tree.kind(node) != .superInitializer) continue;
      if (kind != .classLike || owner == _program.headers.object) {
        own.file.failAt(node, 'no superclass constructor to call');
      }
      if (index < own.initializers.length - 1) {
        own.file.failAt(node, 'super call must come last');
      }
    }
    if (kind == .classLike) return;
    for (final node in own.parameters) {
      final modifiers = ParameterParts(tree.rightPlace(node)).modifiers(tree);
      if (modifiers.has(.isSuper)) {
        own.file.failAt(node, 'no superclass constructor to call');
      }
    }
  }

  // Constructors that call others.

  void _checkForwarded(ConstructorSource own, ClassId owner) {
    if (own.initializers.length > 1) {
      own.file.failAt(
        own.initializers.firstWhere((node) => node != own.forwarded),
        'a redirecting constructor cannot have other initializers',
      );
    }
    final seen = {own.id};
    var next = own;
    while (!next.forwarded.isNone) {
      final name = next.tree.leftName(next.forwarded);
      final id = _constructorOf(owner, name, own.id);
      if (id == .none) return;
      if (_modifiersOf(id).has(.factory)) {
        next.file.failAt(next.forwarded, 'cannot redirect to a factory');
      }
      if (id == own.id) {
        _declarations.fail(id, 'constructor redirects to itself');
      }
      if (!seen.add(id)) return;
      next = ConstructorSource(_program, id);
    }
  }

  DeclarationId _constructorOf(ClassId type, NameId name, DeclarationId from) =>
      _program.members.constructorOf(
        type,
        name == .none ? .unnamed : name,
        _declarations.libraryOf(from),
      );

  /// Checks that the factory [id] does not stand for itself. What it stands
  /// for is in its [body].
  void checkTarget(DeclarationId id, TypedBody body) {
    final seen = {id};
    var next = id, around = body;
    while (_modifiersOf(next).has(.factory)) {
      final own = ConstructorSource(_program, next);
      if (own.target.isNone) return;
      if (next != id) around = Inference(_program, next).infer();
      next = DeclarationId(around.meaning(own.target).index);
      if (next == id) _declarations.fail(id, 'constructor redirects to itself');
      if (!seen.add(next)) return;
    }
  }

  // Constant ones.

  bool _isConstOf(ClassId type, NameId name, DeclarationId from) =>
      _program.members.isConst(
        type,
        name == .none ? .unnamed : name,
        _declarations.libraryOf(from),
      );

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4791-L4880)
  void _checkConst(ConstructorSource own, ClassId owner) {
    if (own.modifiers.has(.factory)) {
      if (own.target.isNone && !own.modifiers.has(.external)) {
        _declarations.fail(own.id, 'a factory with a body cannot be const');
      }
      return;
    }
    if (!own.forwarded.isNone) {
      final name = own.tree.leftName(own.forwarded);
      if (!_isConstOf(owner, name, own.id)) {
        own.file.failAt(own.forwarded, 'target constructor is not const');
      }
      return;
    }
    for (final field in _declarations.inside(owner)) {
      if (!_program.members.isField(field)) continue;
      final modifiers = _modifiersOf(field);
      if (modifiers.has(.isFinal) && modifiers.has(.late)) {
        _declarations.fail(
          field,
          'a class with a const constructor cannot have a late final field',
        );
      }
      if (!modifiers.has(.isFinal)) {
        _declarations.fail(
          own.id,
          'a class with a const constructor can only have final fields',
        );
      }
    }
    if (_declarations.kind(owner) != .classLike) return;
    if (_program.members.mixesFields(owner)) {
      _declarations.fail(
        own.id,
        'a class with a const constructor cannot mix in fields',
      );
    }
    final above = own.initializers
        .where((node) => own.tree.kind(node) == .superInitializer)
        .firstOrNull;
    final name = above == null ? NameId.unnamed : own.tree.leftName(above);
    final superclass = _types.classOf(_program.headers.superclassOf(owner));
    if (!_isConstOf(superclass, name, own.id)) {
      _declarations.fail(own.id, 'superclass constructor is not const');
    }
  }
}

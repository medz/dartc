import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../libraries.dart';
import '../program.dart';
import '../types.dart';
import '../variance.dart';
import 'constructor_source.dart';

/// The words behind which the types above a class are.
enum _Clause() {
  extending,
  mixing,
  on,
  implementing,
}

/// Finds types that can not be above a class.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L663-L893)
final class SupertypeRules(final Program _program) {
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;
  Headers get _headers => _program.headers;

  void check(ClassId id) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final node = _declarations.nodeOf(id);
    final parts = ClassParts(tree.rightPlace(node));
    final all = <(Node, TypeId, _Clause)>[];
    void add(Place list, Iterable<TypeId> types, _Clause clause) {
      for (final (index, type) in types.take(tree.count(list)).indexed) {
        all.add((tree.itemNode(list, index), type, clause));
      }
    }

    final superclass = parts.superclass(tree), on = parts.on(tree);
    if (!superclass.isNone) {
      all.add((superclass, _headers.superclassOf(id), .extending));
    }
    final interfaces = _headers.interfacesOf(id);
    add(parts.mixins(tree), _headers.mixinsOf(id), .mixing);
    add(on, interfaces, .on);
    add(parts.interfaces(tree), interfaces.skip(tree.count(on)), .implementing);
    for (final (node, type, clause) in all) {
      _checkVariance(id, file, node, type);
      final problem = _declarations.kind(id) == .extensionType
          ? null
          : _problemWith(id, _types.classOf(type), clause);
      if (problem != null) file.failAt(node, problem);
      final arguments = _types.arguments(type);
      if (!_program.bounds.isRegular(_types.classOf(type), arguments)) {
        file.failAt(node, 'type argument does not match its bound');
      }
    }
    _checkRepeated(id, file, all);
    if (_declarations.kind(id) == .extensionType) return;
    _checkMarks(id);
    _checkMixins(id, file, all);
    if (_declarations.modifiers(id).has(.mixin)) _checkMixinClass(id);
    if (_isBelowEnum(id)) _checkEnum(id);
  }

  Library _libraryOf(ClassId id) => _declarations.libraryOf(id);
  Modifiers _modifiersOf(ClassId id) => _declarations.modifiers(id);

  static final _closed = Modifiers.base | .isFinal;

  /// Why the class [id] can not have [other] behind a word, or null if it can.
  String? _problemWith(ClassId id, ClassId other, _Clause clause) {
    final isOther = _libraryOf(id) != _libraryOf(other);
    final modifiers = _modifiersOf(other);
    switch (_declarations.kind(other)) {
      case .enumeration:
        return 'an enum cannot be a supertype';
      case .extensionType:
        return 'an extension type cannot be a supertype of a class';
      case .mixin when clause == .extending:
        return 'a mixin cannot be extended';
      case .classLike when clause == .mixing && !modifiers.has(.mixin):
        if (!_isOldMixin(id, other)) return 'class is not a mixin';
      default:
    }
    if (isOther && modifiers.has(.sealed)) {
      return 'a sealed class cannot be a supertype in another library';
    }
    if (_ignoresMarks(id, other)) return null;
    if (isOther && modifiers.has(.isFinal)) {
      return 'a final class cannot be a supertype in another library';
    }
    if (isOther && clause == .extending && modifiers.has(.interface)) {
      return 'an interface class cannot be extended in another library';
    }
    if (clause != .implementing) return null;
    for (final above in [
      other,
      ..._headers.supertypesOf(other).map(_types.classOf),
    ]) {
      if (_libraryOf(above) != _libraryOf(id) &&
          _modifiersOf(above).has(_closed) &&
          !_ignoresMarks(id, above)) {
        return 'a base or final class cannot be implemented in another library';
      }
    }
    return null;
  }

  bool _isOld(ClassId id) => !_libraryOf(id).version.hasClassModifiers;

  /// Whether [other] comes with the language, and [id] is older than the words
  /// that tell what others can do with it. A few could never be above others.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L983-L1008)
  bool _ignoresMarks(ClassId id, ClassId other) =>
      _isOld(id) && _libraryOf(other).isSystem && !_values.contains(other);

  late final _values = {
    for (final name in const ['num', 'int', 'double', 'bool', 'String', 'Null'])
      _program.coreClass(name),
  };

  /// Whether [id] can mix in the class [other], which does not say so, since it
  /// is from a time when no class did.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L917-L940)
  bool _isOldMixin(ClassId id, ClassId other) =>
      (_isOld(other) || _ignoresMarks(id, other)) &&
      _headers.superclassOf(other) == _headers.objectType &&
      _hasFewMixins(other) &&
      _declarations
          .inside(other)
          .every(
            (member) =>
                _declarations.kind(member) != .constructor ||
                _declarations.modifiers(member).has(.factory),
          );

  /// Whether [id] has no mixins, or one if it is another name for `Object` with
  /// that.
  bool _hasFewMixins(ClassId id) =>
      _headers.mixinsOf(id).length ==
      (_modifiersOf(id).has(.application) ? 1 : 0);

  /// Checks that a class below a base or final one tells that, too.
  void _checkMarks(ClassId id) {
    if (_isOld(id)) return;
    if (_declarations.kind(id) == .enumeration) return;
    if (_modifiersOf(id).has(_closed | .sealed)) return;
    for (final type in _headers.supertypesOf(id)) {
      final above = _types.classOf(type);
      if (!_modifiersOf(above).has(_closed)) continue;
      final name = _program.names.text(_declarations.name(above));
      _declarations.fail(
        id,
        "must be base, final or sealed, because '$name' is",
      );
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5171-L5175)
  void _checkRepeated(
    ClassId id,
    SourceFile file,
    List<(Node, TypeId, _Clause)> all,
  ) {
    final seen = {_types.classOf(_headers.superclassOf(id))};
    for (final (node, type, clause) in all) {
      if (clause == .implementing && !seen.add(_types.classOf(type))) {
        file.failAt(node, 'already a supertype of this class');
      }
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5196-L5199)
  void _checkVariance(ClassId id, SourceFile file, Node node, TypeId type) {
    final (first, count) = _headers.variablesOf(id);
    for (var i = 0; i < count; i++) {
      final variable = VariableId(first.index + i);
      final variance = _types.varianceOf(variable, type);
      if (variance == .none || variance == .covariant) continue;
      final name = _program.names.text(_types.nameOf(variable));
      file.failAt(
        node,
        "type parameter '$name' is not allowed in this position of a supertype",
      );
    }
  }

  // Mixins.

  /// Checks that each mixin is applied to what it is on.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L6095-L6108)
  void _checkMixins(
    ClassId id,
    SourceFile file,
    List<(Node, TypeId, _Clause)> all,
  ) {
    final isEnum = _declarations.kind(id) == .enumeration;
    final below = [
      _headers.superclassOf(id),
      if (isEnum) _types.interface(_headers.enumClass),
    ];
    final subtypes = _program.algebra.subtypes;
    for (final (node, type, clause) in all) {
      if (clause != .mixing) continue;
      final mixin = _types.classOf(type);
      if (_declarations.kind(mixin) == .mixin) {
        for (final wanted in _headers.requiredBy(type)) {
          if (below.any((type) => subtypes.isSubtype(type, wanted))) continue;
          final text = _program.texts.of(wanted);
          file.failAt(node, 'mixin needs a superclass that implements $text');
        }
      }
      if (isEnum &&
          (_declarations.inside(mixin).any(_program.members.isField) ||
              _program.members.mixesFields(mixin))) {
        file.failAt(node, 'an enum cannot mix in fields');
      }
      below.add(type);
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L836-L878)
  void _checkMixinClass(ClassId id) {
    if (!_hasFewMixins(id) ||
        _headers.superclassOf(id) != _headers.objectType) {
      _declarations.fail(id, 'a mixin class must extend Object');
    }
    for (final constructor in _declarations.inside(id)) {
      if (_declarations.kind(constructor) != .constructor) continue;
      if (_declarations.modifiers(constructor).has(.factory)) continue;
      if (_isTrivial(constructor)) continue;
      _declarations.fail(
        constructor,
        'a mixin class can only have trivial constructors',
      );
    }
  }

  bool _isTrivial(DeclarationId constructor) {
    final own = ConstructorSource(_program, constructor);
    return !own.modifiers.has(.external) &&
        own.parameters.isEmpty &&
        own.initializers.isEmpty &&
        own.bodies.isEmpty;
  }

  // Enums.

  bool _isBelowEnum(ClassId id) => _headers
      .supertypesOf(id)
      .any((type) => _types.classOf(type) == _headers.enumClass);

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.17/enhanced-enums/feature-specification.md#L141-L170)
  void _checkEnum(ClassId id) {
    final isEnum = _declarations.kind(id) == .enumeration;
    if (!isEnum && !_declarations.isAbstractClass(id)) {
      _declarations.fail(
        id,
        'only an enum or an abstract class can implement Enum',
      );
    }
    for (final name in const ['index', 'hashCode', '==']) {
      final key = _program.names.add(name).index << 2 | Slot.get.index;
      final own = isEnum
          ? _program.members.findImplementation(id, key)
          : _declarations.find(id, key);
      if (own == .none || _declarations.isStatic(own)) continue;
      final owner = _declarations.ownerOf(own);
      if (owner == _headers.object || _declarations.isAbstract(own)) continue;
      _declarations.fail(
        owner == id ? own : id,
        "an enum cannot override '$name'",
      );
    }
    for (final slot in const [Slot.get, Slot.set]) {
      final key = _declarations.valuesName.index << 2 | slot.index;
      final own = _program.members.find(id, key);
      if (own == .none) continue;
      _declarations.fail(
        _declarations.ownerOf(own) == id ? own : id,
        "an enum cannot declare 'values'",
      );
    }
  }
}

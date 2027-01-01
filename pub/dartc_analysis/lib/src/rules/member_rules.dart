import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../members.dart';
import '../program.dart';
import '../types.dart';
import 'covariance.dart';
import 'super_calls.dart';

/// Finds members of a class that can not be there together, that do not fit to
/// those above, or that are missing.
final class MemberRules(final Program _program) {
  Names get _names => _program.names;
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;
  Headers get _headers => _program.headers;
  Members get _members => _program.members;
  late final _covariance = Covariance(_program);
  late final _superCalls = SuperCalls(_program);

  void check(DeclarationId id) {
    _checkNames(id);
    if (_declarations.kind(id) == .extension) return _checkExtension(id);
    final type = ClassId(id.index);
    for (final own in _declarations.inside(id)) {
      _checkStatic(type, own);
      if (_declarations.kind(id) != .extensionType) _checkOwn(type, own);
    }
    if (_declarations.kind(id) == .extensionType) return;
    final keys = _keysOf(type);
    _checkMethods(type, keys);
    _checkMixins(type);
    if (!_declarations.isAbstractClass(id)) _checkImplementations(type, keys);
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.7/static-extension-methods/feature-specification.md#L78-L89)
  void _checkExtension(DeclarationId id) {
    for (final own in _declarations.inside(id)) {
      if (!_isMember(own)) continue;
      for (final slot in const [Slot.get, Slot.set]) {
        final key = _keyOf(own, slot);
        final common = _declarations.find(_headers.object, key);
        if (common == .none || _declarations.isStatic(common)) continue;
        _failFor(own, own, 'is a member of every object');
      }
    }
  }

  Never _failFor(DeclarationId at, DeclarationId member, String message) =>
      _declarations.fail(at, "'${_nameOf(member)}' $message");

  String _nameOf(DeclarationId id) => _names.text(_declarations.name(id));

  int _keyOf(DeclarationId id, Slot slot) => _declarations.keyOf(
    _declarations.name(id),
    _declarations.libraryOf(id),
    slot,
  );

  bool _isMember(DeclarationId id) => switch (_declarations.kind(id)) {
    .function || .variable || .constant || .enumValues => true,
    _ => false,
  };

  // Names.

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2987-L2994)
  void _checkNames(DeclarationId id) {
    final name = _declarations.name(id);
    for (final own in _declarations.inside(id)) {
      final isMember = _isMember(own), declared = _declarations.name(own);
      if (isMember && declared == name && _declarations.kind(id).isClass) {
        _failFor(own, own, 'is the name of its class');
      }
      if (declared != .wildcard && _headers.variableOf(id, declared) != null) {
        _failFor(id, own, 'is also the name of a type parameter');
      }
    }
    final (first, count) = _headers.variablesOf(id);
    for (var i = 0; i < count; i++) {
      final variable = _types.nameOf(VariableId(first.index + i));
      if (variable == .wildcard) continue;
      if (variable == name) {
        _declarations.fail(id, 'a type parameter already has this name');
      }
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5233-L5254)
  void _checkStatic(ClassId type, DeclarationId own) {
    if (!_isMember(own) || !_declarations.isStatic(own)) return;
    final constructor = _declarations.find(type, _keyOf(own, .create));
    if (constructor != .none) {
      _failFor(constructor, own, 'is also a static member');
    }
    for (final slot in const [Slot.get, Slot.set]) {
      final other = _members.find(type, _keyOf(own, slot));
      if (other == .none) continue;
      final isWritten = _declarations.kind(own) != .enumValues;
      _failFor(isWritten ? own : _own(type, other), own, _isBoth);
    }
    final setter = _declarations.find(type, _keyOf(own, .set));
    if (_declarations.isMethod(own) && setter != .none) {
      _failFor(setter, own, 'is also a method');
    }
  }

  // Members above.

  static const _isBoth = 'is static and an instance member';

  /// Where to fail for the member [id] of the instances of [type].
  DeclarationId _own(ClassId type, DeclarationId id) =>
      _declarations.ownerOf(id) == type ? id : type;

  /// The keys of all members of the instances of [type].
  Set<int> _keysOf(ClassId type) {
    final keys = <int>{};
    void add(ClassId type) {
      for (final id in _declarations.inside(type)) {
        if (!_isMember(id) || _declarations.isStatic(id)) continue;
        for (final slot in const [Slot.get, Slot.set]) {
          final key = _keyOf(id, slot);
          if (_declarations.find(type, key) == id) keys.add(key);
        }
      }
    }

    add(type);
    for (final above in _headers.supertypesOf(type)) {
      add(_types.classOf(above));
    }
    return keys;
  }

  /// Checks that no setter has the name of a method.
  void _checkMethods(ClassId type, Set<int> keys) {
    for (final key in keys) {
      final id = _members.find(type, key);
      if (key & 3 != Slot.get.index || !_declarations.isMethod(id)) continue;
      final setter = _members.find(type, key - Slot.get.index + Slot.set.index);
      if (setter == .none) continue;
      final last = setter.index > id.index ? setter : id;
      final first = last == id ? setter : id;
      final at = _own(type, last);
      _failFor(
        at == type ? _own(type, first) : at,
        id,
        'is a method and a setter',
      );
    }
  }

  /// Checks that the member [own] can stand for those above [type].
  void _checkOwn(ClassId type, DeclarationId own) {
    if (!_isMember(own) || _declarations.isStatic(own)) return;
    final self = _headers.thisType(type);
    for (final slot in const [Slot.get, Slot.set]) {
      final key = _keyOf(own, slot);
      if (_declarations.find(type, key) != own) continue;
      for (final above in _headers.directlyAbove(type)) {
        final other = _members.find(_types.classOf(above), key);
        if (other == .none) continue;
        _requireFit(own, (self, own), (above, other), key, slot);
      }
      _checkCovariant(type, own, key, slot);
    }
  }

  /// Fails at [at] if the member [own] does not fit to [above], each seen in a
  /// type. A parameter of it is covariant too where one of the [interfaces]
  /// around it has it so.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5804-L5831)
  void _requireFit(
    DeclarationId at,
    (TypeId, DeclarationId) own,
    (TypeId, DeclarationId) above,
    int key,
    Slot slot, {
    Iterable<TypeId> interfaces = const [],
  }) {
    final (self, id) = own;
    final (type, other) = above;
    if (_declarations.isMethod(id) != _declarations.isMethod(other)) {
      _failFor(
        at,
        id,
        'is a method here and not in the supertype, or the other way around',
      );
    }
    final wanted = _members.typeFound(type, key, other);
    var actual = _members.typeIn(self, id);
    final subtypes = _program.algebra.subtypes;
    bool fits() => slot == .set
        ? subtypes.isSubtype(wanted, actual)
        : subtypes.isSubtype(actual, wanted);
    if (fits()) return;
    final loose = {
      ..._covariance.of(id, slot),
      ..._covariance.inside(interfaces, key),
    };
    if (loose.isNotEmpty) {
      if (slot == .set) return;
      actual = _loosened(actual, loose);
      if (fits()) return;
    }
    final text = _program.texts.of(actual), needed = _program.texts.of(wanted);
    _failFor(at, id, 'has type $text, but the supertype needs $needed');
  }

  /// The type of a method that takes everything for some [parameters].
  TypeId _loosened(TypeId type, Set<int> parameters) {
    final shape = _types.shapeOf(type), top = _headers.objectOrNull;
    TypeId of(int parameter, TypeId type) =>
        parameters.contains(parameter) ? top : type;
    return _types.function(
      shape.result,
      bounds: [for (var i = 0; i < shape.variableCount; i++) shape.bound(i)],
      positional: [
        for (var i = 0; i < shape.positionalCount; i++)
          of(i, shape.positional(i)),
      ],
      required: shape.required,
      named: [
        for (var i = 0; i < shape.namedCount; i++)
          shape
              .named(i)
              .withType(
                of(Covariance.named(shape.named(i).name), shape.named(i).type),
              ),
      ],
    );
  }

  /// Checks that the type of each covariant parameter of [own] is a subtype or
  /// a supertype of all above it.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3189-L3196)
  void _checkCovariant(ClassId type, DeclarationId own, int key, Slot slot) {
    final parameters = _covariance.of(own, slot);
    if (parameters.isEmpty) return;
    final subtypes = _program.algebra.subtypes;
    final self = _members.typeOf(own);
    for (final above in _headers.supertypesOf(type)) {
      final owner = _types.classOf(above),
          other = _declarations.find(owner, key);
      if (other == .none || _declarations.isStatic(other)) continue;
      final wanted = _members.typeIn(above, other);
      for (final parameter in parameters) {
        final a = _parameterOf(self, parameter, slot);
        final b = _parameterOf(wanted, parameter, slot);
        if (a == TypeId.none || b == TypeId.none) continue;
        if (subtypes.isSubtype(a, b) || subtypes.isSubtype(b, a)) continue;
        _failFor(
          own,
          own,
          'has another type for a covariant parameter than the supertype',
        );
      }
    }
  }

  TypeId _parameterOf(TypeId type, int parameter, Slot slot) {
    if (slot == .set) return type;
    final shape = _types.shapeOf(type);
    if (parameter >= 0) {
      return parameter < shape.positionalCount
          ? shape.positional(parameter)
          : TypeId.none;
    }
    for (var i = 0; i < shape.namedCount; i++) {
      final named = shape.named(i);
      if (Covariance.named(named.name) == parameter) return named.type;
    }
    return TypeId.none;
  }

  /// Checks that the members of each mixin can stand for those of what it is
  /// applied to.
  void _checkMixins(ClassId type) {
    final below = [_headers.superclassOf(type)];
    for (final mixin in _headers.appliedTo(type)) {
      final owner = _types.classOf(mixin);
      for (final key in _superCalls.of(owner)) {
        if (_runsIn(below, key)) continue;
        _declarations.fail(type, 'mixin calls an abstract super member');
      }
      for (final own in _declarations.inside(owner)) {
        if (!_isMember(own) || _declarations.isStatic(own)) continue;
        for (final slot in const [Slot.get, Slot.set]) {
          final key = _keyOf(own, slot);
          if (_declarations.find(owner, key) != own) continue;
          for (final other in below) {
            final above = _members.find(_types.classOf(other), key);
            if (above == .none) continue;
            _requireFit(
              type,
              (mixin, own),
              (other, above),
              key,
              slot,
              interfaces: below,
            );
          }
        }
      }
      below.add(mixin);
    }
  }

  /// Whether one of the types [below] a mixin, the first of which is the
  /// superclass, has a body for the member of [key].
  bool _runsIn(List<TypeId> below, int key) {
    final superclass = _types.classOf(below.first);
    // A class with instances has something to run for all of its members.
    if (!_declarations.isAbstractClass(superclass) &&
        _members.find(superclass, key) != .none) {
      return true;
    }
    return _members.findImplementation(superclass, key) != .none ||
        below
            .skip(1)
            .any(
              (mixin) =>
                  _members.findRunning(_types.classOf(mixin), key) != .none,
            );
  }

  // Implementations.

  /// Checks that each member of the instances of [type] is implemented by one
  /// that fits.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3026-L3062)
  void _checkImplementations(ClassId type, Set<int> keys) {
    final self = _headers.thisType(type),
        library = _declarations.libraryOf(type);
    final handler = _members.findImplementation(
      type,
      _program.names.add('noSuchMethod').index << 2 | Slot.get.index,
    );
    final hasHandler = _declarations.ownerOf(handler) != _headers.object;
    for (final key in keys) {
      final id = _members.find(type, key);
      final own = _members.findImplementation(type, key);
      if (own == .none) {
        final isHidden =
            _names.isPrivate(_declarations.name(id)) &&
            _declarations.libraryOf(id) != library;
        final isGiven =
            _declarations.kind(type) == .enumeration &&
            _declarations.ownerOf(id) == _headers.enumClass;
        if (isHidden || isGiven || hasHandler) continue;
        _failFor(_own(type, id), id, 'is not implemented');
      }
      if (own == id && _declarations.ownerOf(own) == type) continue;
      final slot = Slot.values[key & 3];
      _requireFit(type, (self, own), (self, id), key, slot, interfaces: [self]);
    }
  }
}

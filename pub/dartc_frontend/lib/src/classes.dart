part of '../dartc_frontend.dart';

/// The concrete classes a reference can denote, and whether it can be null.
/// Construction supplies a singleton, a conditional takes the union, and calls
/// carry that evidence. A reference of unknown origin can denote every class
/// of its static type.
final class _Instances(
  final List<_Class> classes, {
  final bool nullable = false,
}) implements _Kind {
  @override
  String get key =>
      '${classes.map((c) => '${c.element.name}@${c.tag}').join('|')}'
      '${nullable ? '?' : ''}';

  _Instances get nonNull => nullable ? _Instances(classes) : this;

  @override
  bool operator ==(Object other) => other is _Instances && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Null is the same zero word in the closed and shared ABIs.
bool _managedAndNull(_Kind? a, _Kind? b) =>
    a == _Value.managed && b == _Value.nullValue ||
    b == _Value.managed && a == _Value.nullValue;

_Kind? _joinKinds(_Kind? a, _Kind? b) {
  if (a == b) return a;
  if (_managedAndNull(a, b)) return _Value.managed;
  if (a is _Functions && b is _Functions) {
    return _functions([...a.targets, ...b.targets]);
  }
  if (a == _Value.nullValue && b is _Instances) {
    return _Instances(b.classes, nullable: true);
  }
  if (b == _Value.nullValue && a is _Instances) {
    return _Instances(a.classes, nullable: true);
  }
  if (a is! _Instances || b is! _Instances) return null;
  return _Instances(
    ({...a.classes, ...b.classes}.toList())
      ..sort((a, b) => a.tag.compareTo(b.tag)),
    nullable: a.nullable || b.nullable,
  );
}

final class _Class(
  final InterfaceElement element,
  final List<ClassMember> members,
  final int tag,
  final _Objects objects, [
  final ClassNamePart? namePart,
]) {
  late final type = _Instances([this]);
  late final fields = _fields();

  /// The slots of fields that hold references.
  late final references = [
    for (final MapEntry(key: field, value: slot) in fields.entries)
      if (objects.traced(field)) slot,
  ];
  late final constructors = {
    for (final c in members.whereType<ConstructorDeclaration>())
      c.declaredFragment!.element: (body: c.body, initializers: c.initializers),
    if (namePart case final PrimaryConstructorDeclaration c)
      c.declaredFragment!.element: (
        body: c.body?.body,
        initializers: c.body?.initializers ?? const <ConstructorInitializer>[],
      ),
  };

  Map<FieldElement, int> _fields() {
    if (element.thisType.isDartCoreObject) return {};
    final parent = element.supertype;
    if (element.typeParameters.isNotEmpty ||
        element.mixins.isNotEmpty ||
        parent == null) {
      throw const _OutsideSlice();
    }
    if (element is EnumElement) {
      if (_instanceFields(element).isNotEmpty) throw const _OutsideSlice();
      return {};
    }
    final slots = {
      if (!parent.isDartCoreObject) ...objects.of(parent.element).fields,
    };
    for (final f in _instanceFields(element)) {
      if (f.isLate || f.isExternal || objects.fieldKind(f) == null) {
        throw const _OutsideSlice();
      }
      slots[f] = slots.length;
    }
    return slots;
  }
}

final class _Objects(
  final Iterable<CompilationUnit> units, {
  final int Function()? newTag,
}) {
  late final _finalizable = <InterfaceElement, bool>{};

  // dart:ffi Finalizable includes nullable types and FutureOr recursively.
  bool includesFinalizable(DartType type) => switch (type) {
    TypeParameterType(:final bound) => includesFinalizable(bound),
    InterfaceType() when type.isDartAsyncFutureOr => includesFinalizable(
      type.typeArguments.single,
    ),
    InterfaceType() => finalizable(type.element),
    _ => false,
  };

  bool finalizable(InterfaceElement type) {
    bool marker(InterfaceElement e) =>
        e.name == 'Finalizable' && e.library.uri.toString() == 'dart:ffi';
    return _finalizable[type] ??=
        marker(type) || type.allSupertypes.any((t) => marker(t.element));
  }

  late final classes = _classes();

  Map<InterfaceElement, _Class> _classes() {
    final declarations = units.expand((u) => u.declarations);
    final types = <InterfaceElement, _Class>{};
    for (final node in declarations.whereType<ClassDeclaration>()) {
      final element = node.declaredFragment!.element;
      types[element] = _Class(
        element,
        node.body.members,
        types.length,
        this,
        node.namePart,
      );
    }
    for (final node in declarations.whereType<EnumDeclaration>()) {
      final element = node.declaredFragment!.element;
      types[element] = _Class(element, node.body.members, types.length, this);
    }
    return types;
  }

  /// Only source classes have public tags in a mixed build.
  late final tags = {
    for (final c in classes.values)
      if (c.element is ClassElement) c.element: c.tag,
  };

  late final methods = {
    for (final c in classes.values)
      for (final m in c.members.whereType<MethodDeclaration>())
        m.declaredFragment!.element: m,
  };
  final _symbols = <(String, String), int>{};
  int symbol(String name, LibraryElement library) => _symbols.putIfAbsent((
    name.startsWith('_') ? '${library.uri}' : '',
    name,
  ), () => _symbols.length);

  /// Index each concrete class under its implementing types once. Entries
  /// and specializations use the same tag order even across libraries.
  late final _implementations = _index();

  Map<InterfaceElement, List<_Class>> _index() {
    final byType = <InterfaceElement, List<_Class>>{};
    for (final c in classes.values) {
      if (c.element case ClassElement(isAbstract: true)) continue;
      for (final e in {
        c.element,
        for (final type in c.element.allSupertypes) type.element,
      }) {
        if (classes.containsKey(e)) (byType[e] ??= []).add(c);
      }
    }
    return byType;
  }

  /// What a reference of [type] can denote, if it is a closed user class
  /// that some concrete class implements.
  _Instances? declared(DartType type) {
    if (type is! InterfaceType || type.typeArguments.isNotEmpty) return null;
    final concrete = _implementations[type.element];
    if (concrete == null) return null;
    return _Instances(concrete, nullable: type.nullabilitySuffix != .none);
  }

  /// What a reference of [type] can denote when code compiled elsewhere
  /// passes it: [declared], unless a class without a shared tag,
  /// such as an enum, implements the type or a type that its objects reach
  /// through fields.
  _Instances? closed(DartType type) =>
      _domains.putIfAbsent(type, () => _closed(type, {}));

  final _domains = <DartType, _Instances?>{};

  _Instances? _closed(DartType type, Set<InterfaceElement> seen) {
    final kind = declared(type);
    if (kind == null) return null;
    final bound = (type as InterfaceType).element;
    if (_open.contains(bound)) return null;
    if (!seen.add(bound)) return kind;
    try {
      for (final c in kind.classes) {
        for (final field in c.fields.keys) {
          if (!_int(field.type) && _closed(field.type, seen) == null) {
            return null;
          }
        }
      }
    } on _OutsideSlice {
      return null;
    }
    return kind;
  }

  late final _open = {
    for (final other in _unshared) ...[
      other,
      for (final type in other.allSupertypes) type.element,
    ],
  };

  /// Classes without shared tags and layouts.
  late final _unshared = [
    for (final node in units.expand((u) => u.declarations))
      if (switch (node) {
            EnumDeclaration(:final declaredFragment) =>
              declaredFragment?.element,
            ClassTypeAlias(:final declaredFragment) =>
              declaredFragment?.element,
            _ => null,
          }
          case final InterfaceElement element)
        element,
  ];

  // The public Object() constructor creates a stateless object whose
  // only property is identity. Its exact class is distinct from the
  // declared Object domain, which includes all non-null values.
  _Class? _root;

  _Class of(InterfaceElement element) {
    if (newTag != null && element.thisType.isDartCoreObject) {
      return _root ??= _Class(element, const [], newTag!(), this);
    }
    return classes[element] ?? (throw const _OutsideSlice());
  }

  /// The word a field holds: a raw int or bool, or a traced reference that
  /// is general in a closed program unless its type is a source class.
  _Kind? fieldKind(FieldElement f) {
    if (_int(f.type)) return _Value.integer;
    if (declared(f.type) case final instances?) return instances;
    if (newTag == null) return null;
    if (_listOf(f.type) case final list?) return list;
    return switch (_valueType(f.type)) {
      _Value.boolean => _Value.boolean,
      _Value.floating => _Value.floating,
      _Value.string => _Value.string,
      _Value.managed || _Value.object || _Value.dynamicValue => _Value.managed,
      _ => null,
    };
  }

  bool traced(FieldElement f) => switch (fieldKind(f)) {
    _Value.integer || _Value.boolean || _Value.floating => false,
    _ => true,
  };

  int slot(FieldElement f) =>
      of(f.enclosingElement as InterfaceElement).fields[f.baseElement] ??
      (throw const _OutsideSlice());
}

part of 'elements.dart';

/// What has members and type parameters.
sealed class InstanceElement(super.model, final DeclarationId id)
    extends Element {
  @override
  late final String name = model.text(model.declarations.name(id));
  @override
  late final LibraryElement library = model.libraryOf(id);
  @override
  Element get enclosingElement => library;

  late final List<TypeParameterElement> typeParameters = model.variablesOf(
    id,
    this,
  );
  DartType get thisType;
  @override
  List<Constant> get annotations => model.annotationsOf(id);

  late final List<Element> members = [
    for (final id in model.declarations.inside(id)) ?model.elementOf(id),
  ];

  late final Map<String, ExecutableElement> _methods = {
    for (final e in members)
      if (e is MethodElement) e.name: e,
  };
  late final Map<String, ExecutableElement> _getters = {
    for (final e in members)
      if (e is GetterElement)
        e.name: e
      else if (e is FieldElement)
        e.name: e.getter,
  };
  late final Map<String, ExecutableElement> _setters = {
    for (final e in members)
      if (e is SetterElement)
        e.name: e
      else if (e case FieldElement(:final setter?))
        e.name: setter,
  };

  MethodElement? getMethod(String name) => _methods[name] as MethodElement?;
  GetterElement? getGetter(String name) => _getters[name] as GetterElement?;
  SetterElement? getSetter(String name) => _setters[name] as SetterElement?;

  /// The variables that are declared here.
  late final List<FieldElement> fields = [...members.whereType<FieldElement>()];
}

/// A class, a mixin, an enum or an extension type.
sealed class InterfaceElement(super.model, super.id) extends InstanceElement {
  ClassId get classId => ClassId(id.index);

  /// The name, which the class of another program has too only if it is the
  /// same. See [Model.versions].
  String get versionedName =>
      '$name${model.versions['${library.uri} $name'] ?? ''}';

  @override
  late final InterfaceType thisType =
      model.type(model.headers.thisType(id)) as InterfaceType;

  late final InterfaceType? supertype = _supertype();
  InterfaceType? _supertype() => _typeOr(model.headers.superclassOf(classId));

  InterfaceType? _typeOr(TypeId type) => type == TypeId.none
      ? null
      : model.type(model.members.erasedInside(type)) as InterfaceType;

  late final List<InterfaceType> mixins = _all(
    model.headers.appliedTo(classId),
  );
  late final List<InterfaceType> interfaces = _all(
    model.headers.interfacesOf(classId),
  );
  late final List<InterfaceType> allSupertypes = _all(
    model.headers.supertypesOf(classId),
  );

  List<InterfaceType> _all(List<TypeId> types) => [
    for (final type in types) _typeOr(type)!,
  ];

  /// Whether this class itself has no instances.
  late final bool isAbstract = model.declarations.isAbstractClass(id);

  bool get isPrivate => name.startsWith('_');

  /// Whether only its own library can have classes right below this.
  bool get isClosed =>
      model.declarations.modifiers(id).has(Modifiers.sealed | .isFinal);

  /// Whether this belongs to what C has.
  bool get isForeign => library.isForeign;

  /// Whether this is the class [name] of the core library.
  bool isCore(String name) => _coreName == name;
  late final String? _coreName = library.isDartCore ? name : null;

  /// Whether the instances are the numbers that an instruction takes at once.
  late final bool isLanes =
      library.isInSdk &&
      const {'Float32x4', 'Float64x2', 'Int32x4'}.contains(name);

  bool get isDartCoreObject => _coreName == 'Object';

  late final InterfaceType _plain =
      model.type(model.headers.typeOf(id, const [])) as InterfaceType;

  InterfaceType instantiate(
    List<DartType> arguments, {
    bool isNullable = false,
  }) {
    if (arguments.isEmpty && !isNullable) return _plain;
    final type = model.headers.typeOf(id, [for (final t in arguments) t.id]);
    return model.type(isNullable ? model.types.nullable(type) : type)
        as InterfaceType;
  }

  /// The member of the interface that has this [name] in the code of [from].
  ExecutableElement? getInterfaceMember(
    LibraryElement from,
    String name, {
    bool isSetter = false,
  }) {
    final slot = isSetter ? Slot.set : Slot.get;
    final key = model.declarations.keyOf(
      model.program.names.add(name),
      from.file,
      slot,
    );
    final found = model.members.find(classId, key);
    return found == .none ? null : model.memberOf(found, slot);
  }

  Iterable<ConstructorElement> get constructors => _constructors.values;
  late final Map<String, ConstructorElement> _constructors = {
    for (final e in members)
      if (e is ConstructorElement) e.name: e,
  };

  /// The constructor [name], also if the class has it without a declaration.
  ConstructorElement? getConstructor(String name) => _constructors[name] ??=
      ConstructorElement(model, .none, this, model.program.names.add(name));
}

final class ClassElement(super.model, super.id) extends InterfaceElement;

final class MixinElement(super.model, super.id) extends InterfaceElement {
  @override
  InterfaceType? _supertype() => null;
}

final class EnumElement(super.model, super.id) extends InterfaceElement {
  /// Its values.
  late final List<FieldElement> constants = [
    for (final field in fields)
      if (model.declarations.kind(field.id) == .constant) field,
  ];

  @override
  InterfaceType? _supertype() => model.enumType;
}

final class ExtensionTypeElement(super.model, super.id)
    extends InterfaceElement {
  @override
  InterfaceType? _supertype() => null;

  /// The variable that a value of this type is.
  FieldElement get representation => fields.firstWhere((f) => !f.isStatic);
}

final class ExtensionElement(super.model, super.id) extends InstanceElement {
  late final DartType extendedType = model.type(model.headers.extendedBy(id));
  @override
  DartType get thisType => extendedType;
}

final class TypeAliasElement(super.model, final DeclarationId id)
    extends Element {
  @override
  late final String name = model.text(model.declarations.name(id));
  @override
  late final LibraryElement library = model.libraryOf(id);
  @override
  Element get enclosingElement => library;
  late final List<TypeParameterElement> typeParameters = model.variablesOf(
    id,
    this,
  );
  late final DartType aliasedType = model.type(model.headers.thisType(id));
}

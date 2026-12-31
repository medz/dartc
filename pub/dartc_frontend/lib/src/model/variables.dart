part of 'elements.dart';

abstract interface class VariableElement() implements Element {
  DartType get type;
  bool get isLate;
  bool get isFinal;
}

/// A variable that a library or a class declares, or a value of an enum.
sealed class PropertyInducingElement(super.model, final DeclarationId id)
    extends Element
    implements VariableElement {
  @override
  late final String name = model.text(model.declarations.name(id));
  @override
  late final LibraryElement library = model.libraryOf(id);
  @override
  late final Element enclosingElement = model.ownerOf(id);
  Modifiers get modifiers => model.declarations.modifiers(id);
  @override
  late final DartType type = model.type(model.members.typeOf(id));
  @override
  bool get isLate => modifiers.has(.late);
  @override
  bool get isFinal => modifiers.has(Modifiers.isFinal | .isConst) || isEnumPart;
  bool get isConst => modifiers.has(.isConst) || isEnumPart;

  /// Whether this is a value of an enum, or the list of all of them.
  bool get isEnumPart => switch (model.declarations.kind(id)) {
    .constant || .enumValues => true,
    _ => false,
  };
  late final bool isStatic = model.declarations.isStatic(id);
  bool get isExternal => modifiers.has(.external);
  @override
  List<Constant> get annotations => model.annotationsOf(id);
  bool get isAbstract => modifiers.has(.abstract);

  late final Source source = model.sourceOf(id, this);

  /// The value of a constant.
  Constant get constant => model.constant(model.program.constants.of(id));

  /// What the variable has at first, or none.
  late final Node initializer = () {
    final tree = model.declarations.fileOf(id).tree;
    final node = model.declarations.nodeOf(id);
    return tree.kind(node) == .variable ? tree.rightNode(node) : Node.none;
  }();
  bool get hasInitializer => !initializer.isNone;

  late final GetterElement getter = VariableGetter(model, id, this);
  late final SetterElement? setter = _isSet
      ? VariableSetter(model, id, this)
      : null;
  bool get _isSet => !isFinal || isLate && isFinal && !hasInitializer;
}

final class TopLevelVariableElement(super.model, super.id)
    extends PropertyInducingElement;

final class FieldElement(super.model, super.id)
    extends PropertyInducingElement {
  /// Whether a parameter in the header of its class declares it.
  bool get isParameter {
    final tree = model.declarations.fileOf(id).tree;
    return tree.kind(model.declarations.nodeOf(id)) == .parameter;
  }
}

/// A variable inside of a body.
final class LocalVariableElement(
  final Source source,

  /// What declares it.
  final Node node,
  @override final String name,
  final Modifiers modifiers,

  /// The function or the variable around it.
  @override final Element enclosingElement, {

  /// The patterns that declare it.
  final List<Node> patterns = const [],
}) extends Element implements VariableElement {
  this : super(source.model);

  @override
  LibraryElement get library => source.library;

  /// Where the patterns do not agree, only what follows each `when` can use the
  /// variable, which has the type of its own pattern there.
  @override
  late final DartType type = () {
    final type = source.coerced(node);
    return patterns.every((p) => source.coerced(p) == type)
        ? type
        : model.objectQuestionType;
  }();

  /// Whether cases or alternatives share it.
  bool get isShared => patterns.length > 1;
  bool get isConst => modifiers.has(.isConst);
  @override
  bool get isLate => modifiers.has(.late);
  @override
  bool get isFinal => modifiers.has(.isFinal);
}

/// A parameter that something declares.
final class FormalParameterElement(
  final ExecutableElement owner,

  /// Its node, or none if no source has it.
  final Node node,
  super.name,
  super.type, {
  super.isNamed,
  super.isRequired = true,
  final Modifiers modifiers = .none,

  /// The parameter of the constructor above that this stands for, if no source
  /// has this one.
  final FormalParameterElement? _above,
}) extends Parameter implements VariableElement {
  @override
  Model get model => owner.model;
  @override
  LibraryElement get library => owner.library;
  @override
  Element get enclosingElement => owner;
  @override
  List<Constant> get annotations => const [];
  @override
  bool get isLate => false;
  @override
  bool get isFinal => modifiers.has(.isFinal);

  /// Whether the function tests what it gets for this, since the caller can
  /// know of a type that admits more.
  late final bool isChecked =
      isCovariant || isNarrowed(this, owner.enclosingElement);
  late final bool isCovariant = isDeclaredCovariant(
    this,
    owner.enclosingElement,
  );

  /// Whether this is for a parameter of the constructor above.
  bool get isSuper => modifiers.has(.isSuper);

  /// The variable of the class that this sets, if it does.
  late final FieldElement? field = () {
    final owner = this.owner;
    if (owner is! ConstructorElement || node.isNone) return null;
    final tree = owner.source.tree;
    final sets =
        modifiers.has(.isThis) ||
        owner.isPrimary &&
            (modifiers.has(Modifiers.isFinal | .isVar) ||
                owner.enclosingElement is ExtensionTypeElement);
    if (!sets) return null;
    final name = model.text(tree.leftName(node));
    return owner.enclosingElement.fields.firstWhere(
      (f) => !f.isStatic && f.name == name,
    );
  }();

  /// The parameter of the constructor above that has the value of this one.
  late final FormalParameterElement? above = () {
    final owner = this.owner;
    if (_above != null || !isSuper || owner is! ConstructorElement) {
      return _above;
    }
    final others = owner.superConstructor?.formalParameters ?? const [];
    if (isNamed) return others.where((p) => p.name == name).firstOrNull;
    // The arguments of the call come first, and then no such parameter does.
    final position = owner.formalParameters
        .where((p) => p.isSuper && !p.isNamed)
        .toList()
        .indexOf(this);
    return others.where((p) => !p.isNamed).elementAtOrNull(position);
  }();

  /// The default value, or none.
  late final Node byDefault = node.isNone
      ? Node.none
      : ParameterParts(owner.source.tree.rightPlace(node))
            .byDefault(owner.source.tree);

  /// What this is where nothing is given for it, or null if it has no such
  /// value. One for a constructor above can have it from there.
  late final Constant? defaultValue = () {
    if (!byDefault.isNone) return owner.source.constant(byDefault);
    final above = this.above;
    if (above == null || above.isRequired) return null;
    final value = above.defaultValue;
    if (value == null || node.isNone) return value;
    return owner.source.inherited(node, value);
  }();

  @override
  String toString() => 'parameter $name';

  /// The type of what the function gets for this. That can be null although
  /// [type] has no null, where a caller can leave this out and no code reads
  /// it as that: a factory that redirects hands it on, as a forwarder does.
  late final DartType taken = () {
    if (isRequired || model.isNullable(type)) return type;
    return hasDefault ? type : type.orNull;
  }();

  bool get hasDefault => redirected?.hasDefault ?? defaultValue != null;

  /// The parameter that this one of a redirecting factory is for.
  late final FormalParameterElement? redirected = () {
    final owner = this.owner;
    if (owner is! ConstructorElement || !owner.isFactory) return null;
    final parameters = owner.redirectedConstructor?.formalParameters;
    if (parameters == null) return null;
    return isNamed
        ? parameters.firstWhere((p) => p.name == name)
        : parameters[owner.formalParameters.indexOf(this)];
  }();
}

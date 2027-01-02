part of 'elements.dart';

/// What can be called, or read or set like a variable.
sealed class ExecutableElement(super.model) extends Element {
  @override
  String get name;
  String get displayName => name;
  List<TypeParameterElement> get typeParameters;
  List<FormalParameterElement> get formalParameters;

  /// The types of these and of what it returns name the [typeParameters].
  DartType get returnType;
  FunctionType get type;
  bool get isStatic;
  bool get isExternal;
  bool get isAbstract;

  /// The source that this is in, with what is known of its expressions.
  Source get source;

  /// The body, or none.
  Node get body;
  Modifiers get modifiers;
  bool get isAsynchronous => modifiers.has(.isAsync);
  bool get isGenerator => modifiers.has(.generator);

  /// Where its name is, in bytes from the start of the source.
  int get offset;
}

/// A function that a library, a class or an extension declares.
sealed class DeclaredFunction(super.model, final DeclarationId id)
    extends ExecutableElement {
  /// What tells where this is.
  DeclarationId get place => id;
  @override
  late final Source source = model.sourceOf(place, this);
  @override
  Modifiers get modifiers => model.declarations.modifiers(id);
  @override
  bool get isExternal => modifiers.has(.external);
  @override
  List<Constant> get annotations => model.annotationsOf(id);
  @override
  int get offset => _tree.start(model.declarations.nodeOf(place));

  late final Tree _tree = model.declarations.fileOf(place).tree;
}

/// One that has its own name and body.
sealed class _NamedFunction(super.model, super.id) extends DeclaredFunction {
  @override
  late final String name = model.text(model.declarations.name(id));
  @override
  late final LibraryElement library = model.libraryOf(id);
  @override
  late final Element enclosingElement = model.ownerOf(id);
  @override
  late final List<TypeParameterElement> typeParameters = model.variablesOf(
    id,
    this,
  );
  @override
  late final bool isStatic = model.declarations.isStatic(id);
  @override
  late final bool isAbstract =
      enclosingElement is InstanceElement && model.declarations.isAbstract(id);
  @override
  late final Node body = _parts.body(_tree);

  late final _parts = FunctionParts(
    _tree.rightPlace(model.declarations.nodeOf(id)),
  );
}

/// One whose type as a function is written there. The parts of that can name
/// its own type parameters by their places.
sealed class _TypedFunction(super.model, super.id) extends _NamedFunction {
  late final TypeId _own = model.members.typeOf(id);
  late final List<TypeId> _arguments = [
    for (final p in typeParameters) p.type.id,
  ];

  @override
  late final FunctionType type = model.type(_own) as FunctionType;
  @override
  late final DartType returnType = model.type(
    model.types.open(model.types.shapeOf(_own).result, _arguments),
  );
  @override
  late final List<FormalParameterElement> formalParameters = model.parametersIn(
    this,
    _tree,
    _parts.parameters(_tree),
    model.types.shapeOf(_own),
    _arguments,
  );
}

final class TopLevelFunctionElement(super.model, super.id)
    extends _TypedFunction;

final class MethodElement(super.model, super.id) extends _TypedFunction {
  bool get isOperator => modifiers.has(.operator);
}

/// A getter or a setter, which can be that of a variable.
sealed class PropertyAccessorElement(super.model, super.id)
    extends _NamedFunction {
  /// The variable that this is made from, or that it is in the place of.
  PropertyInducingElement? get variable => null;
  bool get isOriginVariable => variable != null;
}

final class GetterElement(super.model, super.id)
    extends PropertyAccessorElement {
  @override
  FunctionType get type => model.functionType(returnType, const []);
  @override
  late final DartType returnType = model.type(model.members.typeOf(id));
  @override
  List<FormalParameterElement> get formalParameters => const [];
}

final class SetterElement(super.model, super.id)
    extends PropertyAccessorElement {
  @override
  FunctionType get type =>
      model.functionType(model.voidType, [formalParameters.single.type]);
  @override
  DartType get returnType => model.voidType;
  @override
  late final List<FormalParameterElement> formalParameters = _parameters();
  List<FormalParameterElement> _parameters() => model.parametersIn(
    this,
    _tree,
    _parts.parameters(_tree),
    model.types.shapeOf(
      model.types.function(.voidType, positional: [model.members.typeOf(id)]),
    ),
    const [],
  );
}

/// The getter of a [variable].
final class VariableGetter(
  super.model,
  super.id,
  @override final PropertyInducingElement variable,
) extends GetterElement {
  @override
  Node get body => .none;
  @override
  Source get source => variable.source;
  @override
  bool get isAbstract => variable.isAbstract;
}

final class VariableSetter(
  super.model,
  super.id,
  @override final PropertyInducingElement variable,
) extends SetterElement {
  @override
  Node get body => .none;
  @override
  Source get source => variable.source;
  @override
  bool get isAbstract => variable.isAbstract;
  @override
  List<FormalParameterElement> _parameters() => [
    FormalParameterElement(this, .none, variable.name, variable.type),
  ];
}

/// A function inside of a body.
final class LocalFunctionElement(
  super.model,
  @override final Source source,

  /// The node of the function.
  final Node node,

  /// The function or the variable whose source it is in.
  final Element owner,

  /// How many come before it in the source.
  final int nth,
) extends ExecutableElement {
  late final Tree _tree = source.tree;
  late final _parts = FunctionParts(_tree.rightPlace(node));

  @override
  late final String name = _tree.left(node) == 0
      ? ''
      : model.text(_tree.leftName(node));
  @override
  LibraryElement get library => source.library;
  @override
  List<Constant> get annotations => [
    if (_tree.annotations(node) case final list when list != .none)
      for (final annotation in source.all(list)) source.constant(annotation),
  ];
  @override
  Element get enclosingElement => owner;
  @override
  bool get isStatic => false;
  @override
  bool get isExternal => false;
  @override
  bool get isAbstract => false;
  @override
  late final Node body = _parts.body(_tree);
  @override
  late final Modifiers modifiers = _parts.modifiers(_tree);
  @override
  int get offset => _tree.start(node);

  @override
  late final FunctionType type = source.type(node) as FunctionType;
  late final _shape = model.types.shapeOf(type.id);
  late final List<TypeId> _arguments = [
    for (final p in typeParameters) p.type.id,
  ];
  @override
  late final List<TypeParameterElement> typeParameters = [
    for (final p in source.all(_parts.typeParameters(_tree)))
      model.variable(source.body.meaning(p).variable)..owner = this,
  ];
  @override
  late final DartType returnType = model.type(
    model.types.open(_shape.result, _arguments),
  );
  @override
  late final List<FormalParameterElement> formalParameters = model.parametersIn(
    this,
    _tree,
    _parts.parameters(_tree),
    _shape,
    _arguments,
  );
}

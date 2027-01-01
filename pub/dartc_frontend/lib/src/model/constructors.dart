part of 'elements.dart';

/// A constructor. A class can have one without a declaration, which has no
/// [id].
final class ConstructorElement(
  super.model,
  super.id,
  @override final InterfaceElement enclosingElement,
  final NameId _name,
) extends DeclaredFunction {
  bool get _isDeclared => !id.isNone;

  /// A class without constructors stands for the one that it has.
  @override
  DeclarationId get place => _isDeclared ? id : enclosingElement.id;

  @override
  late final String name = model.text(_name);
  @override
  late final String displayName = '${enclosingElement.name}.$name';
  @override
  LibraryElement get library => enclosingElement.library;
  @override
  List<TypeParameterElement> get typeParameters => const [];
  @override
  bool get isStatic => false;
  @override
  bool get isAbstract => false;
  @override
  Modifiers get modifiers => _isDeclared ? super.modifiers : .none;
  bool get isFactory => modifiers.has(.factory);
  bool get isGenerative => !isFactory;
  bool get isPrimary => modifiers.has(.primary);

  late final ConstructorParts parts = ConstructorParts(
    _tree.rightPlace(model.declarations.nodeOf(id)),
  );

  /// The `this` parts in the body of the class, which belong to this one if it
  /// is in the header.
  late final List<Node> primaryBodies = !isPrimary
      ? const []
      : [
          ...ClassParts(
            _tree.rightPlace(model.declarations.nodeOf(enclosingElement.id)),
          ).primaryBodies(_tree),
        ];

  @override
  late final Node body = () {
    if (!_isDeclared) return Node.none;
    for (final other in primaryBodies) {
      return _tree.rightNode(other);
    }
    return parts.body(_tree);
  }();

  late final List<Node> initializers = !_isDeclared
      ? const []
      : [
          for (final list in [
            parts.initializers(_tree),
            for (final other in primaryBodies) _tree.leftPlace(other),
          ])
            for (var i = 0; i < _tree.count(list); i++) _tree.itemNode(list, i),
        ];

  late final TypeId _own = model.members.constructorType(
    enclosingElement.classId,
    _name,
    library.file,
  );
  @override
  late final FunctionType type = model.type(_own) as FunctionType;
  @override
  late final InterfaceType returnType = enclosingElement.thisType;

  /// Whether this only calls the one above, because its class applies mixins
  /// to that.
  bool get isOriginMixinApplication =>
      !_isDeclared &&
      model.declarations.modifiers(enclosingElement.id).has(.application);

  @override
  late final List<FormalParameterElement> formalParameters = () {
    final shape = model.types.shapeOf(_own);
    if (_isDeclared) {
      return model.parametersIn(
        this,
        _tree,
        parts.parameters(_tree),
        shape,
        const [],
      );
    }
    if (!isOriginMixinApplication) return const <FormalParameterElement>[];
    var position = 0;
    return [
      for (final p in superConstructor!.formalParameters)
        FormalParameterElement(
          this,
          .none,
          p.name,
          model.type(
            p.isNamed
                ? shape
                      .named(shape.indexOf(model.program.names.add(p.name!)))
                      .type
                : shape.positional(position++),
          ),
          isNamed: p.isNamed,
          isRequired: p.isRequired,
          above: p,
        ),
    ];
  }();

  /// What names the constructor that a factory only stands for, or none.
  Node get target => _isDeclared ? parts.target(_tree) : Node.none;

  /// The constructor that a factory only stands for, with the type that this
  /// makes there.
  late final (ConstructorElement, InterfaceType)? redirection = () {
    final target = this.target;
    if (target.isNone) return null;
    final made = source.type(target) as FunctionType;
    final type = made.returnType as InterfaceType;
    return (source.constructor(target, type), type);
  }();

  ConstructorElement? get redirectedConstructor {
    final first = initializers.firstOrNull;
    return first != null && _tree.kind(first) == .thisInitializer
        ? source.constructor(first, enclosingElement.thisType)
        : redirection?.$1;
  }

  /// The constructor above that this calls, or null for a factory and where
  /// there is no class above.
  late final ConstructorElement? superConstructor = () {
    final above = enclosingElement.supertype?.element;
    if (isFactory || above == null || enclosingElement is EnumElement) {
      return null;
    }
    if (isOriginMixinApplication) return above.getConstructor(name);
    for (final node in initializers) {
      if (_tree.kind(node) != .superInitializer) continue;
      final name = _tree.leftName(node);
      return above.getConstructor(name == .none ? 'new' : model.text(name));
    }
    return above.getConstructor('new');
  }();

  /// Where this calls [superConstructor], which may be in no words of its own.
  int get superOffset {
    for (final node in initializers) {
      if (_tree.kind(node) == .superInitializer) return _tree.start(node);
    }
    return offset;
  }
}

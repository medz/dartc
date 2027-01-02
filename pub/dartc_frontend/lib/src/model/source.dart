import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'constant.dart';
import 'elements.dart';
import 'model.dart';
import 'types.dart';

/// The source of one declaration outside of bodies, with what is known of its
/// expressions, and of the variables and functions that are inside.
final class Source(
  final Model model,
  final SourceFile file,
  final TypedBody body,

  /// The function or the variable that this is the source of.
  final Element root,
) {
  late final Tree tree = file.tree;
  LibraryElement get library => root.library;

  Kind kind(Node node) => tree.kind(node);
  Node left(Node node) => tree.leftNode(node);
  Node right(Node node) => tree.rightNode(node);

  /// The nodes of a list.
  List<Node> all(Place list) => [
    for (var i = 0; i < tree.count(list); i++) tree.itemNode(list, i),
  ];

  String text(NameId name) => model.text(name);

  DartType type(Node node) => model.type(body.type(node));

  /// The type that the value of [node] gets where it is used, which can be
  /// another one than it has.
  DartType coerced(Node node) {
    final type = body.coerced(node);
    return type == TypeId.none ? this.type(node) : model.type(type);
  }

  /// Whether the source gives the type parameter [p] of a function a bound.
  bool isBounded(TypeParameterElement p) => functions.values.any(
    (function) =>
        all(
          FunctionParts(tree.rightPlace(function.node)).typeParameters(tree),
        ).any(
          (node) =>
              body.meaning(node).variable == p.variable && !right(node).isNone,
        ),
  );

  bool isCoerced(Node node) => body.coerced(node) != TypeId.none;

  /// The type arguments of what [node] calls or makes.
  List<DartType> arguments(Node node) => [
    for (final type in body.arguments(node)) model.type(type),
  ];

  /// What [node] names, reads or calls, or null if only the program that runs
  /// knows. The one that reads a variable stands for it.
  Element? meant(Node node) => _meant(body.meaning(node), .get);

  /// What an assignment to [target] sets.
  Element? written(Node target) => _meant(body.written(target), .set);

  Element? _meant(Meaning meaning, Slot slot) {
    switch (meaning.kind) {
      case .local:
        return local(meaning.local);
      case .variable:
        return model.variable(meaning.variable);
      case .static || .instance || .extension when meaning.index != 0:
        final e = model.elementOf(meaning.declaration);
        return e is PropertyInducingElement
            ? model.memberOf(meaning.declaration, slot)
            : e;
      default:
        return null;
    }
  }

  /// The arguments of the call or the creation [node].
  List<Node> values(Node node) =>
      all(Arguments(tree.rightPlace(node)).values(tree));

  /// The expression of an argument or a field, with its name if it has one.
  (String?, Node) named(Node node) => kind(node) == .named
      ? (text(tree.leftName(node)), right(node))
      : (null, node);

  /// The pattern of a case, and what is behind its `when`.
  (Node, Node) guarded(Node node) =>
      kind(node) == .guarded ? (left(node), right(node)) : (node, Node.none);

  /// The name of the [field] of a pattern, which can be that of the variable in
  /// it.
  String fieldName(Node field) {
    final name = tree.leftName(field);
    if (name != .none) return text(name);
    var pattern = right(field);
    while (kind(pattern) != .variablePattern && kind(pattern) != .namePattern) {
      pattern = left(pattern);
    }
    return text(tree.leftName(pattern));
  }

  /// The type that is written in the pattern of a variable.
  Node writtenType(Node pattern) => kind(pattern) == .variablePattern
      ? tree.nodeAt(tree.rightPlace(pattern), 1)
      : Node.none;

  bool isWildcard(Node pattern) =>
      (kind(pattern) == .variablePattern || kind(pattern) == .namePattern) &&
      tree.leftName(pattern) == .wildcard;

  /// [node] without parentheses around it.
  Node bare(Node node) =>
      kind(node) == .parenthesized ? bare(left(node)) : node;

  /// Whether [node] applies an extension by its name.
  bool isOverride(Node node) =>
      kind(node) == .call &&
      body.meaning(node).kind == .static &&
      meant(node) is ExtensionElement;

  /// Whether [node] makes an object.
  bool isCreation(Node node) =>
      kind(node) == .create ||
      kind(node) == .call &&
          body.meaning(node).kind == .static &&
          meant(node) is! ExtensionElement;

  /// Whether the value of [node] is an object whose method `call` is used where
  /// a function is wanted.
  bool isMadeFunction(Node node) =>
      isCoerced(node) &&
      type(node) is! DynamicType &&
      coerced(node) is FunctionType;

  /// Whether [node] is a class, an extension or a prefix in front of a name, so
  /// that it has no value.
  bool isNoValue(Node node) => switch (kind(node)) {
    .name || .property || .instantiate => body.type(node) == TypeId.none,
    _ => false,
  };

  late final NumberReader numbers = NumberReader(tree.source);

  /// What the type parameters of the function that [node] gives stand for where
  /// one without any is wanted.
  List<DartType> instantiation(Node node) =>
      isMadeFunction(node) ? const [] : callInstantiation(node);

  /// The type arguments of the method `call` that the value of [node] has.
  List<DartType> callInstantiation(Node node) => [
    for (final type in body.instantiation(node)) model.type(type),
  ];

  /// The method `call` of the value of [node].
  Element? callOf(Node node) {
    final member = model.program.lookup.find(
      body.type(node),
      .call,
      .get,
      file,
    );
    return _meant(Meaning.member(member), .get);
  }

  /// The constructor of [type] that [node] means.
  ConstructorElement constructor(Node node, InterfaceType type) {
    final id = body.meaning(node).declaration;
    final name = id.isNone ? NameId.unnamed : model.declarations.name(id);
    return type.element.getConstructor(model.text(name))!;
  }

  late final ConstantExpressions _constants = () {
    final expressions = ConstantExpressions(
      model.program.constants,
      switch (root) {
        PropertyInducingElement(:final id) => id,
        DeclaredFunction(:final id) => id,
        _ => throw StateError('$root has no source.'),
      },
      body,
    );
    for (final node in _index.constants) {
      if (right(node).isNone) continue;
      final local = body.meaning(node).local;
      expressions.locals[local] = expressions.inContext(right(node));
      expressions.constantLocals.add(local);
    }
    return expressions;
  }();

  /// The value of [node], where a constant has to be.
  Constant constant(Node node) => model.constant(_constants.inContext(node));

  /// What the call [node] makes of a constructor that gives constants only.
  Constant made(Node node) =>
      model.constant(_constants.inContext(node, isMade: true));

  /// The default [value] of the parameter above, if [parameter] has it too.
  Constant inherited(Node parameter, Constant value) =>
      model.constant(_constants.inherited(parameter, value.id));

  /// The value of [node] if it is one that is known.
  Constant? constantOr(Node node) {
    try {
      final value = _constants.valueOf(node);
      return value == .unknown ? null : model.constant(value);
    } on ProgramFailure {
      return null;
    }
  }

  // The variables and functions inside.

  /// All functions inside, by their nodes.
  late final Map<Node, LocalFunctionElement> functions = _index.functions;
  late final _Index _index = _Index(this)..read();

  late final _locals = <LocalId, Element>{};

  /// The variable, the parameter or the function that [local] is.
  Element local(LocalId local) => _locals[local] ??= _index.find(local);

  /// The one that [node] means or declares, if it does.
  Element? localAt(Node node) {
    final meaning = body.meaning(node);
    return meaning.kind == .local ? local(meaning.local) : null;
  }

  VariableElement variableAt(Node node) => localAt(node)! as VariableElement;

  /// The whole of what is written here.
  late final List<Node> _roots = [
    switch (root) {
      final PropertyInducingElement variable => model.declarations.nodeOf(
        variable.id,
      ),
      final DeclaredFunction function => model.declarations.nodeOf(function.id),
      _ => throw StateError('$root has no source.'),
    },
    if (root case ConstructorElement(:final primaryBodies)) ...primaryBodies,
  ];
}

/// Which function each variable of a source belongs to.
final class _Index(final Source _source) {
  late final functions = <Node, LocalFunctionElement>{};

  /// The first node of each function, those around others at the end.
  final _firsts = <(Node, LocalFunctionElement)>[];

  /// The variables that `late` or `const` is in front of.
  /// What stands before each local variable.
  late final _modifiers = <Node, Modifiers>{};
  final constants = <Node>[];

  /// The patterns that declare each variable, if more than one does.
  late final patterns = <LocalId, List<Node>>{};
  late Element _owner = _source.root;

  void read() {
    _source._roots.forEach(_see);
  }

  int _first = 0;

  void _see(Node node) {
    final tree = _source.tree, around = _first;
    _first = node.index;
    final kind = tree.kind(node);
    if (kind == .variables) {
      final modifiers = tree.modifiersAt(tree.leftPlace(node), 0);
      final variables = _source.all(tree.rightPlace(node));
      for (final variable in variables) {
        _modifiers[variable] = modifiers;
      }
      if (modifiers.has(.isConst)) constants.addAll(variables);
    }
    if (kind == .variablePattern) {
      final meaning = _source.body.meaning(node);
      if (meaning.kind == .local) {
        (patterns[meaning.local] ??= []).add(node);
      }
    }
    if (kind == .function && !_source._roots.contains(node)) {
      final owner = _owner;
      final function = functions[node] = LocalFunctionElement(
        _source.model,
        _source,
        node,
        owner,
        functions.length,
      );
      _owner = function;
      eachPart(tree, node, _see);
      _owner = owner;
      _firsts.add((Node(_first), function));
    } else {
      eachPart(tree, node, _see);
    }
    if (around != 0 && around < _first) _first = around;
  }

  /// The function around [node], but not [node] itself.
  Element _around(Node node) {
    for (final (first, function) in _firsts) {
      if (first.index <= node.index && node.index < function.node.index) {
        return function;
      }
    }
    return _source.root;
  }

  Element find(LocalId local) {
    final tree = _source.tree, node = _source.body.nodeOf(local);
    if (_firsts.isNotEmpty) {
      if (functions[node] case final function?) return function;
    }
    final owner = _around(node);
    if (tree.kind(node) == .parameter) {
      return switch (owner) {
        final ExecutableElement function => function.formalParameters,
        // Its class has the constructor in its header.
        _ =>
          (owner.enclosingElement! as InterfaceElement).members
              .whereType<ConstructorElement>()
              .firstWhere((c) => c.isPrimary)
              .formalParameters,
      }.firstWhere((p) => p.node == node);
    }
    final name = switch (tree.kind(node)) {
      .loopVariable => tree.rightName(node),
      _ => tree.leftName(node),
    };
    return LocalVariableElement(
      _source,
      node,
      _source.text(name),
      _modifiers[node] ?? .none,
      owner,
      patterns: patterns[local] ?? const [],
    );
  }
}

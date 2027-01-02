part of '../dartc_frontend.dart';

/// What the language or a library calls the construct at [site] that this front
/// end does not build yet. No name of the program is part of it, so equal
/// reasons in several programs ask for the same work.
String unsupportedReason(Site site) => _Reasons(site.source).of(site.node);

/// Why a use of [element], for which there is no body, is refused.
String unsupportedUse(ExecutableElement element) => _use(element, 'using');

String _memberName(ExecutableElement element) {
  if (!element.library.isInSdk) return 'an external function';
  final owner = element.enclosingElement;
  final name = element.displayName;
  final base = element;
  if (base is ConstructorElement) {
    return base.name == 'new'
        ? '${owner?.name}()'
        : '${owner?.name}.'
              '${base.name}';
  }
  return switch (owner) {
    InstanceElement(name: final of) => '$of.$name',
    _ => name,
  };
}

/// The reasons for what is in one [source].
extension type const _Reasons(Source source) {
  String of(Node node) => switch (source.kind(node)) {
    .none || .noBody => _function(),
    .function || .expressionBody => _function(),
    .constructor || .primaryBody => 'this constructor',
    .variable || .loopVariable => _ofType(
      'a variable',
      source.localAt(node) == null ? null : source.variableAt(node).type,
    ),
    .parameter => _ofType('a parameter', source.variableAt(node).type),
    .superInitializer ||
    .thisInitializer ||
    .fieldInitializer => 'this constructor initializer',
    final kind when kind.isStatement => _statement(node, kind),
    final kind when kind.isPattern => 'a pattern',
    final kind => _expression(node, kind),
  };

  String _function() => switch (source.root) {
    ConstructorElement() => 'this constructor',
    final ExecutableElement e when e.body.isNone => 'an external function',
    ExecutableElement(:final typeParameters) when typeParameters.isNotEmpty =>
      'a generic function',
    ExecutableElement(:final returnType) => _ofType(
      'a function with a result',
      returnType,
    ),
    _ => 'this function',
  };

  String _statement(Node node, Kind kind) {
    final tree = source.tree, left = source.left(node);
    switch (kind) {
      case .asserting:
        return 'an assert statement';
      case .forIn || .awaitForIn:
        final iterable = tree.nodeAt(tree.leftPlace(node), 1);
        return _ofType('a for-in loop over a value', source.type(iterable));
      case .forLoop:
        return 'this for statement';
      case .branch when source.kind(left) == .caseCondition:
        return 'an if-case statement';
      case .declareFinal || .declareVar:
        return 'a pattern variable declaration';
      case .returning when !left.isNone:
        return _ofType('returning a value', source.type(left));
      case .switchStatement:
        return _ofType('a switch statement on a value', source.type(left));
      case .tryStatement:
        return 'this try statement';
      case .variables:
        final isLate = tree.modifiersAt(tree.leftPlace(node), 0).has(.late);
        final first = tree.itemNode(tree.rightPlace(node), 0);
        return _ofType(
          'a ${isLate ? 'late ' : ''}local variable',
          source.variableAt(first).type,
        );
      case .yielding || .yieldingAll:
        return 'a yield statement';
      default:
        return 'this statement';
    }
  }

  String _expression(Node node, Kind kind) {
    final left = source.left(node), right = source.right(node);
    switch (kind) {
      case .asType:
        return 'a cast to ${_typeName(source.type(right))}';
      case .isType || .isNotType:
        return 'a test for ${_typeName(source.type(right))}';
      case _ when kind.isAssignment || kind.isIncrement:
        if (source.written(left) case final ExecutableElement target) {
          return _use(target, 'assigning to');
        }
        return kind.isIncrement
            ? _ofType('an expression with a value', source.type(node))
            : _ofType('assigning a value', source.type(right));
      case .awaiting:
        return 'an await expression';
      case .cascade || .nullCascade:
        return 'this cascade';
      case .conditional:
        return _ofType(
          'a conditional expression with a value',
          source.type(node),
        );
      case .function:
        return 'this function literal';
      case .list:
        return _ofType('a list literal', source.type(node));
      case .setOrMap:
        return switch (source.type(node)) {
          InterfaceType(isDartCoreMap: true) => 'a map literal',
          _ => 'a set literal',
        };
      case .record:
        return 'this record';
      case .interpolation:
        return 'this string interpolation';
      case .switchExpression:
        return 'a switch expression';
      case .throwing:
        return _ofType('throwing a value', source.type(left));
      case .call || .create:
        return _call(node, left);
      case _ when _operators.containsKey(kind):
        return switch (source.meant(node)) {
          final ExecutableElement e => _use(e, 'calling'),
          _ => 'the operator ${_operators[kind]} on these operands',
        };
      case .name || .property || .nullProperty || .element || .nullElement:
        return switch (source.meant(node)) {
          final ExecutableElement e => _use(e, 'using'),
          _ => _ofType('a use of a value', source.type(node)),
        };
      default:
        return _ofType('an expression with a value', source.type(node));
    }
  }

  String _call(Node node, Node callee) {
    if (source.isCreation(node)) {
      final type = source.type(node);
      return type is InterfaceType
          ? _use(source.constructor(node, type), 'calling')
          : 'this constructor call';
    }
    final isDynamic = switch (source.kind(callee)) {
      // The name of a class has no type.
      .property || .nullProperty =>
        source.body.type(source.left(callee)) == TypeId.dynamicType,
      _ => false,
    };
    return switch (source.meant(callee)) {
      final ExecutableElement e when _isOfLinux(e) =>
        '${e.name}, which only a program for Linux can call',
      final ExecutableElement e when e.isExternal && _isOfThreads(e) =>
        '${_memberName(e)} with a function that is generic or that only a run tells',
      final ExecutableElement e when e.isExternal && _isOfMemory(e) =>
        '${e.name} ${switch (e.name) {
          'stack' => 'in a function that can suspend, or with a count that is no small constant',
          'text' => 'of what is no constant',
          _ => 'with what is no field or element of this type',
        }}',
      final ExecutableElement e when e is! PropertyAccessorElement => _use(
        e,
        'calling',
      ),
      _ when isDynamic => 'calling a member of a dynamic value',
      _ => 'calling this function value',
    };
  }
}

extension on Kind {
  bool get isStatement =>
      index >= Kind.block.index && index <= Kind.catchClause.index;
  bool get isPattern =>
      index >= Kind.orPattern.index && index <= Kind.fieldPattern.index;
}

String _use(ExecutableElement element, String how) {
  if (element.library.isInSdk || element.isExternal) {
    return '$how ${_memberName(element)}';
  }
  final target = element;
  final kind = switch (target) {
    PropertyAccessorElement(isOriginVariable: true) => 'variable',
    GetterElement() => 'getter',
    SetterElement() => 'setter',
    ConstructorElement() => 'constructor',
    MethodElement(isOperator: true) => 'operator',
    MethodElement() => 'method',
    _ => 'function',
  };
  final owner = target.enclosingElement;
  final generic =
      target.typeParameters.isNotEmpty ||
      owner is InstanceElement && owner.typeParameters.isNotEmpty;
  if (generic) return '$how a generic $kind';
  final article = kind == 'operator' ? 'an' : 'a';
  return switch (target) {
    MethodElement() || TopLevelFunctionElement() || LocalFunctionElement() =>
      '$how $article $kind returning ${_typeName(target.returnType)}',
    SetterElement() => _ofType(
      '$how $article $kind',
      target.formalParameters.firstOrNull?.type,
    ),
    _ => _ofType('$how $article $kind', target.returnType),
  };
}

/// Follows [what] with the kind of [type].
String _ofType(String what, DartType? type) => '$what of ${_typeName(type)}';

String _typeName(DartType? type) => switch (type) {
  null => 'unknown type',
  DynamicType() => 'type dynamic',
  VoidType() => 'type void',
  NeverType() => 'type Never',
  FunctionType() => 'a function type',
  RecordType() => 'a record type',
  TypeParameterType() => 'a type parameter',
  InterfaceType(:final element, :final isNullable) => switch (element) {
    _ when element.library.isInSdk =>
      'type ${element.name}${isNullable ? '?' : ''}',
    EnumElement() => 'an enum type',
    ExtensionTypeElement() => 'an extension type',
    _ when element.typeParameters.isNotEmpty => 'a generic class',
    _ => isNullable ? 'a nullable class type' : 'a class',
  },
};

/// A place in the sources of a program.
typedef Site = ({Source source, Node node});

extension SiteOffset on Site {
  /// Where its text starts, in bytes from the start of the source.
  int get offset => startOf(source.tree, node);
}

/// Where something is, as errors name it.
typedef Position = ({String path, int line, int column});

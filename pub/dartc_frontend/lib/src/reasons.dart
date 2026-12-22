part of '../dartc_frontend.dart';

/// What the language or a library calls the construct [node] that this front
/// end does not build yet. No name of the program is part of it, so equal
/// reasons in several programs ask for the same work.
String unsupportedReason(AstNode node) => switch (node) {
  FunctionDeclaration(:final functionExpression) => unsupportedReason(
    functionExpression,
  ),
  FunctionExpression(:final body, :final declaredFragment) => _functionReason(
    body,
    declaredFragment?.element,
  ),
  MethodDeclaration(:final body, :final declaredFragment) => _functionReason(
    body,
    declaredFragment?.element,
  ),
  ConstructorDeclaration() => 'this constructor',
  FunctionBody() => 'this function body',
  Statement() => _statementReason(node),
  Expression() => _expressionReason(node),
  VariableDeclaration(:final declaredFragment) => _typed(
    'a variable',
    declaredFragment?.element.type,
  ),
  FormalParameter(:final declaredFragment) => _typed(
    'a parameter',
    declaredFragment?.element.type,
  ),
  ConstructorInitializer() => 'this constructor initializer',
  DartPattern() || SwitchExpressionCase() => 'a pattern',
  _ => 'this construct',
};

/// Why a use of [element], for which there is no body, is refused.
String unsupportedUse(ExecutableElement element) => _use(element, 'using');

String _memberName(ExecutableElement element) {
  if (!element.library.isInSdk) return 'an external function';
  final owner = element.enclosingElement;
  final name = element.displayName;
  final base = element.baseElement;
  if (base is ConstructorElement) {
    return base.name == 'new'
        ? '${owner?.name}()'
        : '${owner?.name}.'
              '${base.name}';
  }
  return switch (owner) {
    InstanceElement(name: final of?) => '$of.$name',
    _ => name,
  };
}

String _functionReason(FunctionBody body, ExecutableElement? element) {
  if (body.isGenerator) return 'a generator function';
  if (body.isAsynchronous) return 'an async function';
  if (body is EmptyFunctionBody || body is NativeFunctionBody) {
    return 'an external function';
  }
  if (element == null) return 'this function';
  if (element.typeParameters.isNotEmpty) return 'a generic function';
  for (final parameter in element.formalParameters) {
    final type = _valueType(parameter.type);
    if (type == null) {
      return _typed('a parameter', parameter.type);
    }
  }
  return _typed('a function with a result', element.returnType);
}

String _statementReason(Statement node) => switch (node) {
  AssertStatement() => 'an assert statement',
  ForStatement(forLoopParts: ForEachParts(), awaitKeyword: _?) =>
    'an await for statement',
  ForStatement(forLoopParts: ForEachParts(:final iterable)) => _typed(
    'a for-in loop over a value',
    iterable.staticType,
  ),
  ForStatement() => 'this for statement',
  FunctionDeclarationStatement() => 'a local function',
  IfStatement(caseClause: _?) => 'an if-case statement',
  PatternVariableDeclarationStatement() => 'a pattern variable declaration',
  ReturnStatement(expression: final value?) => _typed(
    'returning a value',
    value.staticType,
  ),
  SwitchStatement(:final expression) => _typed(
    'a switch statement on a value',
    expression.staticType,
  ),
  TryStatement(finallyBlock: _?) => 'a finally clause',
  TryStatement() => 'this try statement',
  VariableDeclarationStatement(:final variables) => _typed(
    'a ${variables.isLate ? 'late ' : ''}local variable',
    variables.variables.first.declaredFragment?.element.type,
  ),
  YieldStatement() => 'a yield statement',
  _ => 'this statement',
};

String _expressionReason(Expression node) => switch (node) {
  AsExpression(:final type) => 'a cast to ${_typeName(type.type)}',
  AssignmentExpression(writeElement: final ExecutableElement target) ||
  PostfixExpression(writeElement: final ExecutableElement target) ||
  PrefixExpression(
    writeElement: final ExecutableElement target,
  ) => _use(target, 'assigning to'),
  AssignmentExpression(:final rightHandSide) => _typed(
    'assigning a value',
    rightHandSide.staticType,
  ),
  AwaitExpression() => 'an await expression',
  BinaryExpression(:final operator, element: null) =>
    'the operator ${operator.lexeme} on these operands',
  BinaryExpression(:final element?) => _use(element, 'calling'),
  CascadeExpression() => 'this cascade',
  ConditionalExpression() => _typed(
    'a conditional expression with a value',
    node.staticType,
  ),
  ConstructorReference() => 'this tear-off',
  FunctionExpression() => 'this function literal',
  FunctionExpressionInvocation() => 'calling this function value',
  IndexExpression(:final element?) => _use(element, 'using'),
  InstanceCreationExpression(:final constructorName) =>
    switch (constructorName.element) {
      final element? => _use(element, 'calling'),
      null => 'this constructor call',
    },
  IsExpression(:final type) => 'a test for ${_typeName(type.type)}',
  ListLiteral() => _typed('a list literal', node.staticType),
  MethodInvocation(methodName: SimpleIdentifier(:final element)) =>
    switch (element) {
      final ExecutableElement target => _use(target, 'calling'),
      _ when node.realTarget?.staticType is DynamicType =>
        'calling a member of a dynamic value',
      _ => 'calling this function value',
    },
  SetOrMapLiteral(:final isMap) => isMap ? 'a map literal' : 'a set literal',
  RecordLiteral() => 'this record',
  StringInterpolation() => 'this string interpolation',
  SwitchExpression() => 'a switch expression',
  ThrowExpression(:final expression) => _typed(
    'throwing a value',
    expression.staticType,
  ),
  TypeLiteral() => 'a type used as a value',
  PropertyAccess(propertyName: SimpleIdentifier(:final element)) ||
  PrefixedIdentifier(identifier: SimpleIdentifier(:final element)) ||
  SimpleIdentifier(:final element) => switch (element) {
    final ExecutableElement target => _use(target, 'using'),
    _ => _typed('a use of a value', node.staticType),
  },
  _ => _typed('an expression with a value', node.staticType),
};

String _use(ExecutableElement element, String how) {
  if (element.library.isInSdk || element.isExternal) {
    return '$how ${_memberName(element)}';
  }
  final target = element.baseElement;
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
    SetterElement() => _typed(
      '$how $article $kind',
      target.formalParameters.firstOrNull?.type,
    ),
    _ => _typed('$how $article $kind', target.returnType),
  };
}

/// Follows [what] with the kind of [type].
String _typed(String what, DartType? type) => '$what of ${_typeName(type)}';

String _typeName(DartType? type) => switch (type) {
  null => 'unknown type',
  DynamicType() => 'type dynamic',
  VoidType() => 'type void',
  NeverType() => 'type Never',
  FunctionType() => 'a function type',
  RecordType() => 'a record type',
  TypeParameterType() => 'a type parameter',
  InterfaceType(:final element, :final nullabilitySuffix) => switch (element) {
    _ when element.library.isInSdk =>
      'type ${element.name}${nullabilitySuffix == .question ? '?' : ''}',
    EnumElement() => 'an enum type',
    ExtensionTypeElement() => 'an extension type',
    _ when element.typeParameters.isNotEmpty => 'a generic class',
    _ => nullabilitySuffix == .question ? 'a nullable class type' : 'a class',
  },
  _ => 'this type',
};

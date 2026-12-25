import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';

import 'reference.dart';

/// Collects the types that the analyzer finds for the expressions and the
/// variables of a source, by the places that the nodes of this package have.
final class ExpectedTypes() extends GeneralizingAstVisitor<void> {
  final types = <int, String>{};
  final _texts = ReferenceTexts();

  /// Where targets are that are only set.
  final _targets = <int>{};

  void read(CompilationUnit unit) {
    unit.accept(this);
    _targets.forEach(types.remove);
  }

  void _add(int offset, DartType? type) {
    if (type != null) types[offset] = _texts.of(type);
  }

  @override
  void visitExpression(Expression node) {
    super.visitExpression(node);
    if (_placeOf(node) case final place? when !_isInstantiated(node)) {
      _add(place, node.staticType);
    }
    if (node is AssignmentExpression) {
      final target = node.leftHandSide;
      _targets.add(_placeOf(target) ?? target.offset);
    }
    if (node is PostfixExpression || node is PrefixExpression) {
      final operand = node is PostfixExpression
          ? node.operand
          : (node as PrefixExpression).operand;
      if (node is PostfixExpression && node.operator.lexeme == '!') return;
      if (node is PostfixExpression || _isStep(node)) {
        _targets.add(_placeOf(operand) ?? operand.offset);
      }
    }
  }

  /// Whether [node] names a method that is called with type arguments. It has
  /// the type with those here.
  static bool _isInstantiated(Expression node) => switch (node.parent) {
    MethodInvocation(:final methodName, typeArguments: _?) =>
      methodName == node,
    _ => false,
  };

  static bool _isStep(Expression node) =>
      node is PrefixExpression &&
      const {'++', '--'}.contains(node.operator.lexeme);

  static int? _placeOf(Expression node) => switch (node) {
    BinaryExpression() => node.operator.offset,
    IsExpression() => node.isOperator.offset,
    AsExpression() => node.asOperator.offset,
    AssignmentExpression() => node.operator.offset,
    PatternAssignment() => node.equals.offset,
    PrefixExpression() => node.operator.offset,
    PostfixExpression() => node.operator.offset,
    ConditionalExpression() => node.question.offset,
    ListLiteral() => node.typeArguments?.offset ?? node.leftBracket.offset,
    SetOrMapLiteral() => node.typeArguments?.offset ?? node.leftBracket.offset,
    RecordLiteral() => node.leftParenthesis.offset,
    InstanceCreationExpression(keyword: null) => node.argumentList.offset,
    InstanceCreationExpression() => node.offset,
    InvocationExpression() => node.argumentList.offset,
    IndexExpression() => node.leftBracket.offset,
    PropertyAccess() => node.propertyName.offset,
    PrefixedIdentifier() => node.identifier.offset,
    CascadeExpression() => null,
    FunctionReference(typeArguments: final types?) => types.offset,
    FunctionReference() => _placeOf(node.function),
    ImplicitCallReference() || ConstructorReference() => null,
    _ => node.offset,
  };

  // Those that are no parts of bodies.

  @override
  void visitDirective(Directive node) {}

  @override
  void visitAnnotation(Annotation node) {}

  @override
  void visitGenericFunctionType(GenericFunctionType node) {}

  @override
  void visitTypeAlias(TypeAlias node) {}

  @override
  void visitRethrowExpression(RethrowExpression node) {}

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final parent = node.parent;
    if (parent is! FunctionDeclaration) {
      return super.visitFunctionExpression(node);
    }
    if (parent.parent is! CompilationUnit) {
      _add(parent.name.offset, node.staticType);
    }
    node.visitChildren(this);
  }

  @override
  void visitDotShorthandPropertyAccess(DotShorthandPropertyAccess node) =>
      _add(node.offset, node.staticType);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.parent?.parent is VariableDeclarationStatement ||
        node.parent?.parent is ForPartsWithDeclarations) {
      _add(node.name.offset, node.declaredFragment?.element.type);
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    _add(node.name.offset, node.declaredFragment?.element.type);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    _add(node.name.offset, node.declaredFragment?.element.type);
    super.visitDeclaredVariablePattern(node);
  }

  @override
  void visitFormalParameter(FormalParameter node) {
    if (node.name case final name?) {
      _add(name.offset, node.declaredFragment?.element.type);
    }
    super.visitFormalParameter(node);
  }
}

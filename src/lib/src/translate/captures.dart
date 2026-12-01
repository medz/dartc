import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import 'assigned.dart';
import 'primary.dart';

/// Which variables the closures inside one declaration use.
///
/// The initializer of a `late` local variable, which is evaluated later, counts
/// as a closure, and is told by the variable's declaration. So does the body of
/// an `async` function or generator, which then is told by itself.
final class Captures._(
  final Map<AstNode, Set<Element>> _captured,
  final Set<Element> _cells,
) {
  factory of(AstNode declaration) {
    final visitor = _Captures();
    declaration.accept(visitor);
    // A delayed initializer has no resolved function body of its own.
    late final assigned = assignedIn(declaration);
    return Captures._(visitor.captured, {
      for (final MapEntry(:key, :value) in visitor.captured.entries)
        if (key is! FunctionBody)
          for (final variable in value)
            if (variable is VariableElement &&
                !variable.isLate &&
                (key is FunctionExpression
                    ? key.body.isPotentiallyMutatedInScope(variable)
                    : assigned.contains(variable)))
              variable,
    });
  }

  /// The outer variables and local functions that [closure] uses.
  List<Element> usedBy(AstNode closure) => [...?_captured[closure]];

  /// Whether closures share changes of [variable].
  bool isCell(Object variable) => _cells.contains(variable);
}

final class _Captures() extends RecursiveAstVisitor<void> {
  final captured = <AstNode, Set<Element>>{};

  /// The closures around, and where each element is declared among them.
  final _closures = <Set<Element>>[];
  final _depths = <Element, int>{};

  void _declare(Element? element) {
    // Constants are the same everywhere.
    if (element == null) return;
    if (element is VariableElement && element.isConst) return;
    _depths[variableOf(element)] = _closures.length;
  }

  void _use(Element? element) {
    if (element == null || _closures.isEmpty) return;
    final variable = variableOf(element), depth = _depths[variable];
    if (depth == null) return;
    for (var i = depth; i < _closures.length; i++) {
      _closures[i].add(variable);
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // The function of a declaration outside of any other is no closure.
    final parent = node.parent;
    final isClosure =
        parent is! FunctionDeclaration ||
        parent.parent is FunctionDeclarationStatement;
    void visit() => super.visitFunctionExpression(node);
    isClosure ? _within(node, visit) : visit();
  }

  @override
  void visitBlockFunctionBody(BlockFunctionBody node) =>
      _visitBody(node, () => super.visitBlockFunctionBody(node));

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) =>
      _visitBody(node, () => super.visitExpressionFunctionBody(node));

  void _visitBody(FunctionBody node, void Function() visit) =>
      node.isAsynchronous || node.isGenerator ? _within(node, visit) : visit();

  void _within(AstNode closure, void Function() visit) {
    _closures.add(captured[closure] = {});
    visit();
    _closures.removeLast();
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is FunctionDeclarationStatement) {
      _declare(node.declaredFragment?.element);
    }
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    _declare(element);
    void visit() => super.visitVariableDeclaration(node);
    final isLater =
        element is LocalVariableElement &&
        element.isLate &&
        node.initializer != null;
    isLater ? _within(node, visit) : visit();
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    _declare(node.declaredFragment?.element);
    super.visitDeclaredVariablePattern(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    _declare(node.declaredFragment?.element);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitCatchClauseParameter(CatchClauseParameter node) {
    _declare(node.declaredFragment?.element);
    super.visitCatchClauseParameter(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final parameter in node.parameters) {
      _declare(parameter.declaredFragment?.element);
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _use(node.element);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    _use(node.element);
    super.visitAssignedVariablePattern(node);
  }

  void _useWritten(CompoundAssignmentExpression node) {
    _use(node.writeElement);
    _use(node.readElement);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _useWritten(node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _useWritten(node);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _useWritten(node);
    super.visitPostfixExpression(node);
  }
}

/// The member or top-level declaration that [node] is part of.
///
/// Where a field of a class with a primary constructor is initialized, whose
/// parameters that can use, it is the class.
AstNode declarationOf(AstNode node) {
  var found = node;
  while (found.parent is! CompilationUnit &&
      found.parent is! ClassBody &&
      found.parent != null) {
    found = found.parent!;
  }
  final owner = found.parent?.parent;
  final isPart = found is FieldDeclaration || found is PrimaryConstructorBody;
  return isPart && hasPrimary(owner) ? owner! : found;
}

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// The tokens and marks of [source] that a Printer has to write, from the tree
/// of another parser.
List<String> reference(String source, String path) {
  final unit = parseString(content: source, path: path).unit;
  final result = <String>[];
  _write(unit, result);
  return result;
}

/// [tokens] with the words in front of each declaration in one order, which
/// a tree does not keep.
List<String> ordered(List<String> tokens) {
  const words = {
    'external', 'abstract', 'static', 'covariant', 'late', 'final', 'var', //
    'const', 'factory', 'base', 'interface', 'sealed', 'mixin', 'required',
  };
  final result = <String>[], run = <String>[];
  for (final token in tokens) {
    if (words.contains(token)) {
      run.add(token);
    } else {
      result
        ..addAll(run..sort())
        ..add(token);
      run.clear();
    }
  }
  return result..addAll(run);
}

const _dropped = {',', ';', ''};

void _write(AstNode node, List<String> to) {
  if (node is Comment || node is ScriptTag) return;
  // Without an argument, the parentheses say nothing.
  if (node is ArgumentList &&
      node.arguments.isEmpty &&
      node.parent is EnumConstantArguments) {
    return;
  }
  if (node is ParenthesizedPattern) return _write(node.pattern, to);
  if (node is DottedName) {
    return to.add(node.tokens.map((t) => t.lexeme).join());
  }
  final parts = node.childEntities.toList();
  parts.whereType<Annotation>().forEach((a) => _write(a, to));
  final mark = _markOf(node);
  if (mark != null) to.add('⟨$mark');
  if (node is ConstructorDeclaration) {
    final words = {'external', 'const', 'factory'};
    parts.removeRange(0, parts.indexOf(node.parameters));
    for (
      Token? t = node.firstTokenAfterCommentAndMetadata;
      t != null && words.contains(t.lexeme);
      t = t.next
    ) {
      to.add(t.lexeme);
    }
    to.add(node.name?.lexeme ?? 'new');
  }
  for (final child in parts) {
    if (child is Annotation) continue;
    if (child is AstNode) {
      _write(child, to);
    } else {
      final token = child as Token, text = token.lexeme;
      if (_dropped.contains(text) && !token.type.name.startsWith('STRING')) {
        continue;
      }
      if (node is ClassBody || node is EnumBody) continue;
      if (node is SymbolLiteral && node.components.contains(token)) {
        if (token == node.components.first) {
          to.add(node.components.map((t) => t.lexeme).join('.'));
        }
        continue;
      }
      to.addAll(_textOf(token, node));
    }
  }
  if (mark != null) to.add('⟩');
}

List<String> _textOf(Token token, AstNode node) {
  final isLiteral =
      node is Literal && node is! TypedLiteral && node is! SymbolLiteral ||
      node is InterpolationString;
  if (isLiteral && node is! RecordLiteral) return ['@${token.offset}'];
  if (token.lexeme == r'${' || token.lexeme == r'$') return const [];
  if (node is InterpolationExpression) return const [];
  if (node is IndexExpression && token.lexeme == '?[') return const ['?', '['];
  return [token.lexeme];
}

String? _markOf(AstNode node) => switch (node) {
  FunctionExpression(parent: FunctionDeclaration()) => null,
  VariableDeclarationList(parent: FieldDeclaration()) => null,
  VariableDeclarationList(parent: TopLevelVariableDeclaration()) => null,
  NamedType(parent: ConstructorName() || ObjectPattern()) => null,
  PostfixExpression(operator: Token(lexeme: '!')) => null,
  BinaryExpression() || IsExpression() || AsExpression() => 'e',
  ConditionalExpression() || AssignmentExpression() => 'e',
  PrefixExpression() || PostfixExpression() || AwaitExpression() => 'e',
  ThrowExpression() || CascadeExpression() || SwitchExpression() => 'e',
  PatternAssignment() => 'e',
  FunctionExpression() => 'd',
  VariableDeclarationStatement() || FunctionDeclarationStatement() => null,
  PatternVariableDeclarationStatement() || AssertStatement() => null,
  Statement() || IfElement() || ForElement() => 's',
  TypeAnnotation() => 't',
  DartPattern() => 'p',
  FormalParameter() || TypeParameter() => 'f',
  RecordTypeAnnotationField() => 'f',
  VariableDeclarationList() || PatternVariableDeclaration() => 'v',
  DeclaredIdentifier() => 'v',
  FieldDeclaration() || TopLevelVariableDeclaration() => 'v',
  EnumConstantDeclaration() => null,
  ClassMember() || CompilationUnitMember() => 'd',
  _ => null,
};

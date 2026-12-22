import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// How the Dart VM can run a class of our dart:core.
enum _Mode() {
  /// Values of the class come from the VM, so our members become extension
  /// members, and a call to one of them names the extension.
  extension,

  /// The class holds no code of ours, and the one of the VM stands for it.
  dropped,

  /// Our class implements the one of the VM, whose name the types keep.
  implementing,

  /// The VM lets no other library implement its class, so every use is
  /// renamed.
  renamed,
}

const _language = {
  'int',
  'double',
  'num',
  'bool',
  'String',
  'Object',
  'Null',
  'Function',
  'Record',
};

const _interfaces = {
  'Comparable',
  'Deprecated',
  'Enum',
  'Iterator',
  'MapEntry',
  'Match',
  'Pattern',
  'Sink',
  'StackTrace',
  'StringSink',
  'Symbol',
  'Type',
  'pragma',
};

/// Interfaces with a member whose type is a renamed class.
const _unrelated = {'Uri'};

/// Members of every object, which an extension cannot declare.
const _ofObject = {'hashCode', 'toString', 'noSuchMethod', 'runtimeType'};

bool _isCore(Element? element) =>
    element?.library?.uri.toString() == 'dart:core';

_Mode? _modeOf(Element? element) => switch (element) {
  InterfaceElement(:final name?) when _isCore(element) && element.isPublic =>
    _language.contains(name)
        ? _Mode.extension
        : _interfaces.contains(name) || !_hasCode(element)
        ? _Mode.dropped
        : _unrelated.contains(name) ||
              element is ClassElement &&
                  (element.isFinal || element.isBase || element.isSealed)
        ? _Mode.renamed
        : _Mode.implementing,
  _ => null,
};

/// Whether a member of [element] is written. The VM's class stands for one that
/// is not.
bool _hasCode(InterfaceElement element) => [
  ...element.methods,
  ...element.getters,
  ...element.constructors.where((constructor) => constructor.isFactory),
].any(_isWritten);

String _ours(String name) => 'Our$name';

/// Whether [element] has a body in our library that can stand for the one of
/// the VM. A call to a member of every object runs the one of its class.
bool _isWritten(ExecutableElement element) =>
    !element.isExternal &&
    !element.isAbstract &&
    (element.isStatic ||
        !const {'Object', 'Null'}.contains(element.enclosingElement?.name));

/// The text of [unit] as the Dart VM can run it. [uriOf] gives the URI for an
/// import. A [program] creates our collections for its literals.
String rewriteUnit(
  ResolvedUnitResult unit, {
  required String Function(String uri) uriOf,
  required bool program,
}) {
  final rewriter = _Rewriter(unit.content, uriOf, program);
  unit.unit.accept(rewriter);
  return rewriter.result();
}

final class _Rewriter(
  final String _text,
  final String Function(String uri) _uriOf,
  final bool _program,
) extends RecursiveAstVisitor<void> {
  final _edits = <({int offset, int length, String text, int order})>[];

  void _replace(int offset, int end, String text) => _edits.add((
    offset: offset,
    length: end - offset,
    text: text,
    order: _edits.length,
  ));

  void _around(AstNode node, String before, String after) {
    _replace(node.offset, node.offset, before);
    _replace(node.end, node.end, after);
  }

  String result() {
    _edits.sort((a, b) {
      final byOffset = a.offset.compareTo(b.offset);
      return byOffset != 0 ? byOffset : a.order.compareTo(b.order);
    });
    final out = StringBuffer();
    var at = 0;
    for (final edit in _edits) {
      if (edit.offset < at) continue; // Inside text that was removed.
      out.write(_text.substring(at, edit.offset));
      out.write(edit.text);
      at = edit.offset + edit.length;
    }
    out.write(_text.substring(at));
    return '$out';
  }

  @override
  void visitComment(Comment node) {}

  @override
  void visitAnnotation(Annotation node) {}

  @override
  void visitImportDirective(ImportDirective node) => _directive(node);

  @override
  void visitExportDirective(ExportDirective node) => _directive(node);

  void _directive(NamespaceDirective node) {
    final uri = node.uri.stringValue!;
    _replace(node.uri.offset, node.uri.end, "'${_uriOf(uri)}'");
  }

  /// The function of the VM stands for one that the compiler builds: it has no
  /// body, or one that is only a call of itself.
  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final isBuilt = switch (node.functionExpression.body) {
      ExpressionFunctionBody(expression: MethodInvocation(:final methodName)) =>
        methodName.element == node.declaredFragment!.element,
      _ => false,
    };
    if (node.externalKeyword == null && !isBuilt) {
      super.visitFunctionDeclaration(node);
    } else {
      _replace(node.offset, node.end, '');
    }
  }

  /// The extension of the VM stands for one that needs the compiler.
  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    final element = node.declaredFragment!.element;
    if ([...element.methods, ...element.getters].any((e) => e.isExternal)) {
      _replace(node.offset, node.end, '');
    } else {
      super.visitExtensionDeclaration(node);
    }
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final element = node.declaredFragment!.element;
    switch (_modeOf(element)) {
      case null:
        super.visitClassDeclaration(node);
      case _Mode.dropped:
        _replace(node.offset, node.end, '');
      case _Mode.extension:
        _extension(node, element);
      case final mode:
        _class(node, element, mode);
    }
  }

  void _class(ClassDeclaration node, ClassElement element, _Mode mode) {
    final name = element.name!;
    final token = node.namePart.typeName;
    _replace(token.offset, token.end, _ours(name));
    if (mode == _Mode.implementing) {
      final variables = element.typeParameters.map((t) => t.name).join(', ');
      final type = variables.isEmpty ? name : '$name<$variables>';
      final clause = node.implementsClause;
      final at = clause?.end ?? node.body.offset;
      _replace(at, at, clause == null ? 'implements $type ' : ', $type');
    }
    super.visitClassDeclaration(node);
  }

  void _extension(ClassDeclaration node, ClassElement element) {
    final name = element.name!;
    _replace(
      node.offset,
      node.body.offset,
      'extension ${_ours(name)} on $name ',
    );
    for (final member in (node.body as BlockClassBody).members) {
      final isWritten = switch (member) {
        MethodDeclaration() =>
          member.name.lexeme != '==' &&
              _isWritten(member.declaredFragment!.element),
        ConstructorDeclaration() =>
          member.factoryKeyword != null &&
              member.externalKeyword == null &&
              member.constKeyword == null,
        FieldDeclaration() => member.isStatic,
        _ => false,
      };
      if (!isWritten) {
        _replace(member.offset, member.end, '');
        continue;
      }
      if (member is MethodDeclaration &&
          !member.isStatic &&
          _ofObject.contains(member.name.lexeme)) {
        _replace(member.name.end, member.name.end, 'Of$name');
      }
      if (member case ConstructorDeclaration(:final factoryKeyword?)) {
        // An extension has no constructors, so a static method stands for it.
        _replace(factoryKeyword.offset, factoryKeyword.end, 'static $name');
        _replace(member.typeName!.offset, member.period!.end, '');
      }
      member.accept(this);
    }
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final element = node.declaredFragment!.element.enclosingElement;
    final mode = _modeOf(element);
    if (node.typeName case final name?
        when mode == _Mode.implementing || mode == _Mode.renamed) {
      _replace(name.offset, name.end, _ours(name.name));
    }
    super.visitConstructorDeclaration(node);
  }

  @override
  void visitNamedType(NamedType node) {
    final mode = _modeOf(node.element);
    final parent = node.parent;
    final names = switch (parent) {
      ExtendsClause() => mode != _Mode.extension,
      ImplementsClause() || WithClause() => true,
      MixinOnClause() || ClassTypeAlias() => true,
      ConstructorName(:final element?) =>
        mode != _Mode.extension || _isWritten(element),
      _ => false,
    };
    if (mode == _Mode.renamed ||
        names && mode != null && mode != _Mode.dropped) {
      _replace(node.name.offset, node.name.end, _ours(node.name.lexeme));
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    final isRenamed = switch (_modeOf(element)) {
      _Mode.implementing || _Mode.renamed => true,
      _Mode.extension => switch (node.parent) {
        MethodInvocation(:final methodName) => _isStaticOfOurs(methodName),
        PrefixedIdentifier(:final identifier) => _isStaticOfOurs(identifier),
        _ => false,
      },
      _ => false,
    };
    if (isRenamed) _replace(node.offset, node.end, _ours(node.name));
  }

  bool _isStaticOfOurs(SimpleIdentifier member) => switch (member.element) {
    final ExecutableElement element => _isWritten(element),
    _ => false,
  };

  /// Names the extension or our class where the VM's class lacks [member].
  void _target(Expression? target, SimpleIdentifier member) {
    final element = member.element;
    if (target == null ||
        target is SuperExpression ||
        element is! ExecutableElement ||
        element.isStatic) {
      return;
    }
    final owner = element.enclosingElement;
    if (_modeOf(owner) == _Mode.extension && _isWritten(element)) {
      _around(target, '${_ours(owner!.name!)}(', ')');
      if (_ofObject.contains(member.name)) {
        _replace(member.end, member.end, 'Of${owner.name}');
      }
    } else if (element.isPrivate) {
      final type = target.staticType;
      if (type is InterfaceType &&
          _modeOf(type.element) == _Mode.implementing) {
        _around(target, '(', ' as ${_ours('$type')})');
      }
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // The language gives an int for these if both numbers are ints.
    final member = node.methodName;
    if (const {'clamp', 'remainder'}.contains(member.name) &&
        _modeOf(member.element?.enclosingElement) == _Mode.extension) {
      _around(node, '(', ' as ${node.staticType})');
    }
    _target(node.target, node.methodName);
    super.visitMethodInvocation(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    _target(node.target, node.propertyName);
    super.visitPropertyAccess(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    _target(node.prefix, node.identifier);
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final element = node.element;
    if (element != null &&
        _modeOf(element.enclosingElement) == _Mode.extension &&
        node.operator.type != TokenType.EQ_EQ &&
        node.operator.type != TokenType.BANG_EQ &&
        _isWritten(element)) {
      _around(
        node.leftOperand,
        '${_ours(element.enclosingElement!.name!)}(',
        ')',
      );
    }
    super.visitBinaryExpression(node);
  }

  @override
  void visitListLiteral(ListLiteral node) {
    _collection(node, 'List', node.isConst);
    super.visitListLiteral(node);
  }

  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) {
    _collection(node, node.isMap ? 'Map' : 'Set', node.isConst);
    super.visitSetOrMapLiteral(node);
  }

  void _collection(Expression node, String name, bool isConst) {
    final type = node.staticType! as InterfaceType;
    if (!_program || isConst || _modeOf(type.element) == _Mode.dropped) return;
    final arguments = type.typeArguments;
    _around(node, '${_ours(name)}<${arguments.join(', ')}>.of(', ')');
  }
}

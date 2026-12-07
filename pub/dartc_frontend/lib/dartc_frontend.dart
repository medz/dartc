import 'package:analyzer/dart/ast/ast.dart' hide Declaration;
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

/// The functions of a library that this front end builds, in the order of
/// their declarations, and the C names of those exported as C functions whose
/// parameters and result are `Int64`.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Map<Declaration, String> exports,
});

/// Builds SSA MIR directly from the resolved [units] of one library. Functions
/// with constructs this front end does not build are left out.
LibraryMir buildLibraryMir(Iterable<CompilationUnit> units) {
  final functions = <MirFunction>[];
  final exports = <Declaration, String>{};
  final named = <String, int>{};
  for (final unit in units) {
    for (final node in unit.declarations.whereType<FunctionDeclaration>()) {
      final element = node.declaredFragment!.element;
      final export = _exportedName(element);
      if (export != null) named.update(export, (n) => n + 1, ifAbsent: () => 1);
      if (element is! TopLevelFunctionElement) continue;
      final body = _build(element, node.functionExpression.body);
      if (body == null) continue;
      functions.add(body);
      if (export != null && _exportsWords(element)) {
        exports[body.declaration] = export;
      }
    }
  }
  // A C name that is not a name, or is given twice, is refused elsewhere.
  exports.removeWhere((_, name) => named[name] != 1 || !_cName.hasMatch(name));
  return (functions: functions, exports: exports);
}

/// The declaration that MIR calls [element] by.
Declaration declarationOf(TopLevelFunctionElement element) =>
    (library: '${element.library.uri}', name: element.displayName);

final _cName = RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$');

MirFunction? _build(TopLevelFunctionElement element, FunctionBody body) {
  if (!_signature(element) || body.isAsynchronous || body.isGenerator) {
    return null;
  }
  try {
    return _Builder(element).build(body);
  } on _OutsideSlice {
    return null;
  }
}

/// The value kinds this front end builds.
enum _Value() {
  integer,
  boolean,
}

_Value? _valueType(DartType? type) {
  if (type == null || type.nullabilitySuffix != .none) return null;
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreBool) return .boolean;
  return null;
}

bool _int(DartType? type) => _valueType(type) == .integer;

bool _signature(TopLevelFunctionElement element) =>
    !element.library.isInSdk &&
    element.typeParameters.isEmpty &&
    _int(element.returnType) &&
    element.formalParameters.every(
      (p) => p.isRequiredPositional && _int(p.type),
    );

/// What C calls [element], if it is exported.
String? _exportedName(Element element) {
  final value = _export(element);
  if (value == null) return null;
  return value.getField('symbol')?.toStringValue() ?? element.displayName;
}

DartObject? _export(Element element) {
  for (final annotation in element.metadata.annotations) {
    final value = annotation.computeConstantValue();
    final type = value?.type?.element;
    if (type?.name == 'Export' &&
        '${type?.library?.uri}' ==
            'package:dartc/src/interop/annotation.dart') {
      return value;
    }
  }
  return null;
}

/// Where the type of each parameter and of the result is `Int64` of
/// `dart:ffi`, a C function has the convention of the Dart function.
bool _exportsWords(TopLevelFunctionElement element) {
  final value = _export(element)!;
  final native = (value.type! as InterfaceType).typeArguments.single;
  bool word(DartType type) =>
      type is InterfaceType &&
      type.element.name == 'Int64' &&
      '${type.element.library.uri}' == 'dart:ffi';
  return native is FunctionType &&
      word(native.returnType) &&
      native.formalParameters.length == element.formalParameters.length &&
      native.formalParameters.every((p) => p.isRequiredPositional) &&
      native.formalParameters.map((p) => p.type).every(word);
}

final class const _OutsideSlice() implements Exception;

final class _Block(final int id, final List<int> parameters) {
  final definitions = <(int, MirOp)>[];
  late Transfer end;
}

final class _Builder(final TopLevelFunctionElement element) {
  final _locals = <Element, int>{};
  final _blocks = <_Block>[];
  late _Block _current;
  var _nextValue = 0;

  _Block _block([int parameters = 0]) {
    final block = _Block(_blocks.length, [
      for (var i = 0; i < parameters; i++) _nextValue++,
    ]);
    _blocks.add(block);
    return block;
  }

  MirFunction build(FunctionBody body) {
    final parameters = element.formalParameters;
    _current = _block(parameters.length);
    for (final (i, parameter) in parameters.indexed) {
      _locals[parameter] = _current.parameters[i];
    }
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        _return(expression);
      case BlockFunctionBody(:final block):
        if (!_statement(block)) throw const _OutsideSlice();
      default:
        throw const _OutsideSlice();
    }
    return MirFunction(declarationOf(element), [
      for (final block in _blocks)
        BasicBlock(block.id, block.parameters, block.definitions, block.end),
    ]);
  }

  void _return(Expression expression) {
    if (!_int(expression.staticType)) throw const _OutsideSlice();
    final value = _expression(expression);
    _current.end = Return(value);
  }

  /// Whether every path through [statement] returned.
  bool _statement(Statement statement) {
    switch (statement) {
      case Block(:final statements):
        return statements.any(_statement);
      case VariableDeclarationStatement(:final variables)
          when !variables.isLate:
        for (final variable in variables.variables) {
          final element = variable.declaredFragment!.element;
          final init = variable.initializer;
          final type = _valueType(element.type);
          if (init == null ||
              type == null ||
              type != _valueType(init.staticType)) {
            throw const _OutsideSlice();
          }
          _locals[element] = _expression(init);
        }
        return false;
      case ReturnStatement(expression: final value?):
        _return(value);
        return true;
      case IfStatement(
        caseClause: null,
        :final expression,
        :final thenStatement,
        :final elseStatement,
      ):
        return _if(expression, thenStatement, elseStatement);
      default:
        throw const _OutsideSlice();
    }
  }

  bool _if(Expression condition, Statement then, Statement? otherwise) {
    final test = _condition(condition);
    final yes = _block(), no = _block();
    _current.end = Branch(test, Edge(yes.id), Edge(no.id));
    _current = yes;
    final yesReturns = _statement(then), yesExit = _current;
    _current = no;
    final noReturns = otherwise != null && _statement(otherwise);
    if (yesReturns) return noReturns;
    if (noReturns) {
      _current = yesExit;
    } else {
      final join = _block();
      yesExit.end = Jump(Edge(join.id));
      _current.end = Jump(Edge(join.id));
      _current = join;
    }
    return false;
  }

  int _define(MirOp operation) {
    final id = _nextValue++;
    _current.definitions.add((id, operation));
    return id;
  }

  int _condition(Expression node) {
    if (_valueType(node.staticType) != .boolean) throw const _OutsideSlice();
    return _expression(node);
  }

  int _expression(Expression node) => switch (node) {
    SimpleIdentifier(:final element) when _locals.containsKey(element) =>
      _locals[element]!,
    IntegerLiteral(value: final value?) when _int(node.staticType) => _define(
      IntLiteral(value),
    ),
    ParenthesizedExpression(:final expression) => _expression(expression),
    BinaryExpression(:final leftOperand, :final rightOperand)
        when _int(leftOperand.staticType) &&
            _int(rightOperand.staticType) &&
            node.element?.library.isDartCore == true =>
      _binary(node),
    ConditionalExpression() when _int(node.staticType) => _conditional(node),
    MethodInvocation(
      realTarget: null,
      typeArguments: null,
      methodName: SimpleIdentifier(
        element: final TopLevelFunctionElement target,
      ),
    )
        when _signature(target) =>
      _call(target, node.argumentList),
    _ => throw const _OutsideSlice(),
  };

  int _binary(BinaryExpression node) {
    final left = _expression(node.leftOperand);
    final right = _expression(node.rightOperand);
    return _define(switch (node.operator.lexeme) {
      '+' => IntAdd(left, right),
      '<' => IntLess(left, right),
      _ => throw const _OutsideSlice(),
    });
  }

  int _conditional(ConditionalExpression node) {
    final test = _condition(node.condition), yes = _block(), no = _block();
    _current.end = Branch(test, Edge(yes.id), Edge(no.id));
    _current = yes;
    final a = _expression(node.thenExpression), yesExit = _current;
    _current = no;
    final b = _expression(node.elseExpression), join = _block(1);
    yesExit.end = Jump(Edge(join.id, [a]));
    _current.end = Jump(Edge(join.id, [b]));
    _current = join;
    return join.parameters.single;
  }

  int _call(TopLevelFunctionElement target, ArgumentList list) {
    final arguments = <int>[];
    for (final argument in list.arguments) {
      if (argument is! Expression || !_int(argument.staticType)) {
        throw const _OutsideSlice();
      }
      arguments.add(_expression(argument));
    }
    return _define(StaticCall(declarationOf(target), arguments));
  }
}

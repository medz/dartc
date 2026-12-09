import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/builder.dart';
part 'src/bindings.dart';

/// The compiled Dart bodies and the facts discovered while building them.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Set<Declaration> guarded,
  Map<Declaration, BindingInitializer> initializers,
  Declaration? command,
  Set<Declaration> integerAbi,
  Map<Declaration, Set<int>> listParameters,
});

/// Builds SSA MIR directly from the resolved [units]. Functions
/// with constructs this front end does not build are left out.
LibraryMir buildLibraryMir(
  Iterable<CompilationUnit> units, {
  TopLevelFunctionElement? entry,
  Iterable<CompilationUnit> Function(LibraryElement)? sdkUnits,
  Set<Declaration> services = const {},
  Map<Declaration, int>? signatures,
}) {
  final functions = <MirFunction>[];
  final integerAbi = <Declaration>{};
  final listParameters = <Declaration, Set<int>>{};
  final sources = _FunctionSources(units, sdkUnits);
  final pending = <Declaration, (ExecutableElement, List<_Value>)>{};
  final scheduled = <Declaration>{};
  final executable = entry != null;
  Declaration request(ExecutableElement e, List<_Value> args) {
    final id = _instance(e, args);
    signatures?[id] = e.formalParameters.length;
    if (!services.contains(id) && scheduled.add(id)) pending[id] = (e, args);
    return id;
  }

  for (final variable
      in sources.variables.keys.whereType<TopLevelVariableElement>()) {
    final getter = variable.getter;
    if (!variable.isConst && getter != null && _binding(getter)) {
      request(getter, []);
    }
  }
  for (final node in sources.userFunctions) {
    final e = node.declaredFragment!.element;
    if (e is! TopLevelFunctionElement || !_signature(e, executable)) continue;
    final types = e.formalParameters.map((p) => _valueType(p.type)!).toList();
    // Object parameters acquire their representation at ordinary call sites.
    if (!types.contains(_Value.object)) request(e, types);
  }
  Declaration? command;
  while (pending.isNotEmpty) {
    final id = pending.keys.first;
    final (element, types) = pending.remove(id)!;
    final body = sources.build(element, executable, id, types, request);
    if (body == null) continue;
    functions.add(body);
    if (element == entry && _commandSignature(entry!)) command = id;
    if (_int(element.returnType) &&
        !element.library.isInSdk &&
        element.formalParameters.every((p) => _int(p.type)) &&
        body.blocks.every(
          (b) => b.definitions.every((d) => isNonthrowingScalarOp(d.$2)),
        )) {
      integerAbi.add(id);
    }
    final lists = {
      for (final (i, t) in types.indexed)
        if (t == _Value.stringList) i,
    };
    if (lists.isNotEmpty) listParameters[id] = lists;
  }
  return (
    functions: functions,
    guarded: sources.guarded,
    initializers: sources.initializers,
    command: command,
    integerAbi: integerAbi,
    listParameters: listParameters,
  );
}

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) => (
  library: '${element.library.uri}',
  name: switch (element) {
    GetterElement() => 'get:${element.displayName}',
    SetterElement() => 'set:${element.displayName}',
    _ => element.displayName,
  },
);

Declaration _instance(ExecutableElement e, List<_Value> types) {
  final id = declarationOf(e);
  final representations = [
    for (final (i, p) in e.formalParameters.indexed)
      if (_valueType(p.type) == _Value.object) types[i].name,
  ];
  return representations.isEmpty
      ? id
      : (library: id.library, name: '${id.name}<${representations.join(',')}>');
}

final class _FunctionSources(
  final Iterable<CompilationUnit> units,
  final Iterable<CompilationUnit> Function(LibraryElement)? _sdkUnits,
) {
  late final userFunctions = _functions(units).toList();
  final guarded = <Declaration>{};
  late final initializers = {
    for (final MapEntry(key: variable, value: node) in variables.entries)
      if (variable is TopLevelVariableElement &&
          !variable.isConst &&
          _int(variable.type))
        if (node.initializer case final init?)
          declarationOf(variable.getter!): BindingInitializer(variable, init),
  };
  late final variables = {
    for (final unit in units)
      for (final group
          in unit.declarations.whereType<TopLevelVariableDeclaration>())
        for (final v in group.variables.variables)
          v.declaredFragment!.element: v,
  };
  late final _nodes = {
    for (final n in userFunctions) n.declaredFragment!.element: n,
  };
  final _read = <LibraryElement>{};

  MirFunction? build(
    ExecutableElement element,
    bool executable,
    Declaration id,
    List<_Value> types,
    Declaration Function(ExecutableElement, List<_Value>) request,
  ) {
    if (element
        case PropertyAccessorElement(
          isOriginVariable: true,
          variable: final TopLevelVariableElement variable,
        )
        when _int(variable.type)) {
      final init = variables[variable]?.initializer;
      if (init == null) return null;
      final getter = declarationOf(variable.getter!);
      final binding = initializers[getter];
      if (binding == null) return null;
      request(variable.getter!, []);
      if (variable.setter case final setter?) request(setter, [_Value.integer]);
      return _Builder(
        element,
        executable,
        request,
      ).accessor(id, getter, init, binding.startsAtZero);
    }
    if (element.library.isInSdk && _read.add(element.library)) {
      for (final n in _functions(_sdkUnits?.call(element.library) ?? [])) {
        _nodes[n.declaredFragment!.element] = n;
      }
    }
    final node = _nodes[element];
    return node == null
        ? null
        : _build(
            element,
            node.functionExpression.body,
            executable,
            id,
            types,
            request,
            guarded,
          );
  }

  static Iterable<FunctionDeclaration> _functions(
    Iterable<CompilationUnit> units,
  ) => units.expand((u) => u.declarations.whereType<FunctionDeclaration>());
}

MirFunction? _build(
  ExecutableElement element,
  FunctionBody body,
  bool executable,
  Declaration declaration,
  List<_Value> types,
  Declaration Function(ExecutableElement, List<_Value>) request,
  Set<Declaration> guarded,
) {
  if (!_signature(element, executable) ||
      body.isAsynchronous ||
      body.isGenerator) {
    return null;
  }
  try {
    final builder = _Builder(element, executable, request);
    final function = builder.build(body, declaration, types);
    if (builder.guarded) guarded.add(declaration);
    return function;
  } on _OutsideSlice {
    return null;
  }
}

/// The value kinds this front end builds.
enum _Value() {
  integer,
  floating,
  boolean,
  stringList,
  string,
  object,
  nullValue,
  callback,
  record,
  recordCallback,
}

int _recordWidth(DartType? type) {
  if (type is! RecordType || type.nullabilitySuffix != .none) return 0;
  bool word(RecordTypeField f) =>
      f.type.isDartCoreInt && f.type.nullabilitySuffix == .none;
  if (!type.positionalFields.every(word) || !type.namedFields.every(word)) {
    return 0;
  }
  return type.positionalFields.length + type.namedFields.length;
}

_Value? _valueType(DartType? type) {
  if (type == null) return null;
  if (type.isDartCoreNull) return .nullValue;
  if (type.isDartCoreObject) return .object;
  if (type is FunctionType &&
      type.typeParameters.isEmpty &&
      type.formalParameters.length == 1 &&
      type.formalParameters.single.isRequiredPositional) {
    final arg = type.formalParameters.single.type;
    if (type.returnType is VoidType &&
        arg.isDartCoreString &&
        arg.nullabilitySuffix == .none) {
      return .callback;
    }
    if (type.nullabilitySuffix == .none &&
        type.returnType.isDartCoreInt &&
        type.returnType.nullabilitySuffix == .none &&
        _recordWidth(arg) > 0) {
      return .recordCallback;
    }
  }
  if (type.nullabilitySuffix != .none) return null;
  if (type.isDartCoreString) return .string;
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreDouble) return .floating;
  if (type.isDartCoreBool) return .boolean;
  if (_recordWidth(type) != 0) return .record;
  if (type is InterfaceType &&
      type.isDartCoreList &&
      type.typeArguments.single.isDartCoreString &&
      type.typeArguments.single.nullabilitySuffix == .none) {
    return .stringList;
  }
  return null;
}

bool _int(DartType? type) => _valueType(type) == .integer;

bool _numeric(DartType? type) => switch (_valueType(type)) {
  _Value.integer || _Value.floating => true,
  _ => false,
};

CallSignature _callSignature(ExecutableElement element) {
  final returnsDouble = element.returnType.isDartCoreDouble;
  final recordResult = _recordWidth(element.returnType);
  if (!returnsDouble &&
      recordResult == 0 &&
      !element.formalParameters.any(
        (p) => p.type.isDartCoreDouble || p.type is RecordType,
      )) {
    return const CallSignature();
  }
  return CallSignature(
    returnsDouble: returnsDouble,
    recordResult: recordResult,
    recordParameters: {
      for (final (i, p) in element.formalParameters.indexed)
        if (_recordWidth(p.type) case final width when width != 0) i: width,
    },
    doubles: {
      for (final (i, p) in element.formalParameters.indexed)
        if (p.type.isDartCoreDouble) i,
    },
  );
}

/// The native entry supplies either no argument or the process argument list.
bool _commandSignature(TopLevelFunctionElement element) {
  if (element.returnType is! VoidType || element.typeParameters.isNotEmpty) {
    return false;
  }
  return switch (element.formalParameters) {
    [] => true,
    [FormalParameterElement(isRequiredPositional: true, :final type)] =>
      _valueType(type) == .stringList,
    _ => false,
  };
}

bool _signature(ExecutableElement element, bool executable) =>
    (executable || !element.library.isInSdk) &&
    element.typeParameters.isEmpty &&
    (_numeric(element.returnType) ||
        _recordWidth(element.returnType) > 0 ||
        element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          p.isRequiredPositional &&
          (switch (_valueType(p.type)) {
            .integer || .floating || .record || .recordCallback => true,
            null => false,
            _ => executable,
          }),
    );

final class const _OutsideSlice() implements Exception;

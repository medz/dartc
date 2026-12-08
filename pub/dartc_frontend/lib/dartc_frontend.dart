import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/assigned_bindings.dart';
part 'src/builder.dart';
part 'src/bindings.dart';

/// The compiled Dart bodies and the C interfaces of their exports.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Map<Declaration, String> exports,
  Map<Declaration, IntegerAbi> exportAbis,
  Set<Declaration> exportRoots,
  Map<Declaration, BindingInitializer> initializers,
  AssignedBindings assigned,
  Declaration? command,
  Set<Declaration> integerAbi,
  Map<Declaration, Set<int>> listParameters,
});

/// Builds SSA MIR directly from the resolved [units] of one library. Functions
/// with constructs this front end does not build are left out.
LibraryMir buildLibraryMir(
  Iterable<CompilationUnit> units, {
  TopLevelFunctionElement? entry,
  Iterable<CompilationUnit> Function(LibraryElement)? sdkUnits,
  Set<Declaration> services = const {},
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
    if (!services.contains(id) && scheduled.add(id)) pending[id] = (e, args);
    return id;
  }

  final native = _discover(sources, executable, request);
  Declaration? command;
  while (pending.isNotEmpty) {
    final id = pending.keys.first;
    final (element, types) = pending.remove(id)!;
    final body = sources.build(element, executable, id, types, request);
    if (body == null) continue;
    functions.add(body);
    if (element == entry && _commandSignature(entry!)) command = id;
    if ((element is PropertyAccessorElement || _signature(element, false)) &&
        _usesIntegerAbi(body)) {
      integerAbi.add(id);
    }
    final lists = {
      for (final (i, t) in types.indexed)
        if (t == _Value.stringList) i,
    };
    if (lists.isNotEmpty) listParameters[id] = lists;
  }
  if (sources.guarded.isNotEmpty) {
    final proven = returningIntegerFunctions(functions).total;
    functions.removeWhere(
      (f) =>
          sources.guarded.contains(f.declaration) &&
          !proven.contains(f.declaration),
    );
  }
  return (
    functions: functions,
    exports: native.names,
    exportRoots: native.roots,
    exportAbis: native.abis,
    initializers: sources.initializers,
    assigned: sources.assigned,
    command: command,
    integerAbi: integerAbi,
    listParameters: listParameters,
  );
}

({
  Map<Declaration, String> names,
  Map<Declaration, IntegerAbi> abis,
  Set<Declaration> roots,
})
_discover(
  _FunctionSources sources,
  bool executable,
  Declaration Function(ExecutableElement, List<_Value>) request,
) {
  final exports = <Declaration, String>{};
  final exportAbis = <Declaration, IntegerAbi>{};
  final exportRoots = <Declaration>{};
  final named = <String, int>{};
  for (final variable
      in sources.variables.keys.whereType<TopLevelVariableElement>()) {
    final getter = variable.getter;
    if (!variable.isConst && getter != null && _binding(getter)) {
      request(getter, []);
    }
  }
  for (final node in sources.userFunctions) {
    final e = node.declaredFragment!.element;
    final annotation = exportAnnotation(e);
    final export = annotation == null
        ? null
        : annotation.getField('symbol')?.toStringValue() ?? e.displayName;
    if (export != null) {
      named.update(export, (n) => n + 1, ifAbsent: () => 1);
      exportRoots.add(declarationOf(e));
    }
    if (e is! TopLevelFunctionElement || !_signature(e, executable)) continue;
    final types = e.formalParameters.map((p) => _valueType(p.type)!).toList();
    // Object parameters acquire their representation at ordinary call sites.
    if (!types.contains(_Value.object)) request(e, types);
    if (export != null && annotation != null) {
      final abi = integerExportAbi(annotation, types.length);
      if (abi != null) {
        final declaration = declarationOf(e);
        exports[declaration] = export;
        exportAbis[declaration] = abi;
      }
    }
  }
  exports.removeWhere((id, name) => named[name] != 1 || !_cName.hasMatch(name));
  return (names: exports, abis: exportAbis, roots: exportRoots);
}

/// A mixed caller can enter only bodies that exchange unboxed integers and
/// use only integer operations and the current isolate’s integer bindings.
bool _usesIntegerAbi(MirFunction body) => body.blocks.every(
  (block) => block.definitions.every(
    (d) => switch (d.$2) {
      IntLiteral() ||
      IntAdd() ||
      IntSubtract() ||
      IntLess() ||
      StaticCall() ||
      ReadBinding() ||
      WriteBinding() => true,
      _ => false,
    },
  ),
);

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
  late final assigned = AssignedBindings._(
    (e) => _nodes[e]?.functionExpression.body,
    initializers,
  );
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
        assigned,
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
            assigned,
          );
  }

  static Iterable<FunctionDeclaration> _functions(
    Iterable<CompilationUnit> units,
  ) => units.expand((u) => u.declarations.whereType<FunctionDeclaration>());
}

final _cName = RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$');

MirFunction? _build(
  ExecutableElement element,
  FunctionBody body,
  bool executable,
  Declaration declaration,
  List<_Value> types,
  Declaration Function(ExecutableElement, List<_Value>) request,
  Set<Declaration> guarded,
  AssignedBindings assigned,
) {
  if (!_signature(element, executable) ||
      body.isAsynchronous ||
      body.isGenerator) {
    return null;
  }
  try {
    final builder = _Builder(element, executable, request, assigned);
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
  boolean,
  stringList,
  string,
  object,
  nullValue,
  callback,
}

_Value? _valueType(DartType? type) {
  if (type == null) return null;
  if (type.isDartCoreNull) return .nullValue;
  if (type.isDartCoreObject) return .object;
  if (type is FunctionType &&
      type.returnType is VoidType &&
      type.typeParameters.isEmpty &&
      type.formalParameters.length == 1 &&
      type.formalParameters.single.isRequiredPositional &&
      _valueType(type.formalParameters.single.type) == .string) {
    return .callback;
  }
  if (type.nullabilitySuffix != .none) return null;
  if (type.isDartCoreString) return .string;
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreBool) return .boolean;
  if (type is InterfaceType &&
      type.isDartCoreList &&
      type.typeArguments.single.isDartCoreString &&
      type.typeArguments.single.nullabilitySuffix == .none) {
    return .stringList;
  }
  return null;
}

bool _int(DartType? type) => _valueType(type) == .integer;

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
    (_int(element.returnType) ||
        executable && element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          p.isRequiredPositional &&
          (_int(p.type) || executable && _valueType(p.type) != null),
    );

final class const _OutsideSlice() implements Exception;

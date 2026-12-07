import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/builder.dart';

/// The functions of a library that this front end builds, in the order of
/// their declarations, and the C names of those exported as C functions whose
/// parameters and result are `Int64`.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Map<Declaration, String> exports,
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
  final exports = <Declaration, String>{};
  final named = <String, int>{};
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

  Declaration? command;
  for (final node in sources.userFunctions) {
    final e = node.declaredFragment!.element;
    final export = _exportedName(e);
    if (export != null) named.update(export, (n) => n + 1, ifAbsent: () => 1);
    if (e is! TopLevelFunctionElement || !_signature(e, executable)) continue;
    final types = e.formalParameters.map((p) => _valueType(p.type)!).toList();
    // Object parameters acquire their representation at ordinary call sites.
    if (!types.contains(_Value.object)) request(e, types);
    if (export != null && _exportsWords(e)) exports[declarationOf(e)] = export;
  }
  while (pending.isNotEmpty) {
    final id = pending.keys.first;
    final (element, types) = pending.remove(id)!;
    final node = sources[element];
    if (node == null) continue;
    final body = _build(
      element,
      node.functionExpression.body,
      executable,
      id,
      types,
      request,
    );
    if (body == null) continue;
    functions.add(body);
    if (element == entry && _commandSignature(entry!)) command = id;
    if (_signature(element, false) && _usesIntegerAbi(body)) integerAbi.add(id);
    final lists = {
      for (final (i, t) in types.indexed)
        if (t == _Value.stringList) i,
    };
    if (lists.isNotEmpty) listParameters[id] = lists;
  }
  // A C name that is not a name, or is given twice, is refused elsewhere.
  final built = functions.map((f) => f.declaration).toSet();
  exports.removeWhere(
    (id, name) =>
        !built.contains(id) || named[name] != 1 || !_cName.hasMatch(name),
  );
  return (
    functions: functions,
    exports: exports,
    command: command,
    integerAbi: integerAbi,
    listParameters: listParameters,
  );
}

/// A mixed caller can enter only bodies that exchange unboxed integers and
/// reach no new-runtime service, data address or borrowed storage.
bool _usesIntegerAbi(MirFunction body) => body.blocks.every(
  (block) => block.definitions.every(
    (d) => switch (d.$2) {
      IntLiteral() || IntAdd() || IntLess() || StaticCall() => true,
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
  late final _nodes = {
    for (final n in userFunctions) n.declaredFragment!.element: n,
  };
  final _read = <LibraryElement>{};

  FunctionDeclaration? operator [](ExecutableElement e) {
    if (e.library.isInSdk && _read.add(e.library)) {
      for (final n in _functions(_sdkUnits?.call(e.library) ?? [])) {
        _nodes[n.declaredFragment!.element] = n;
      }
    }
    return _nodes[e];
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
) {
  if (!_signature(element, executable) ||
      body.isAsynchronous ||
      body.isGenerator) {
    return null;
  }
  try {
    return _Builder(
      element,
      executable,
      request,
    ).build(body, declaration, types);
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

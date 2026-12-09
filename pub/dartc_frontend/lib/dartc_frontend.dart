import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/builder.dart';
part 'src/bindings.dart';
part 'src/objects.dart';
part 'src/invocations.dart';

/// The compiled Dart bodies and the facts discovered while building them.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Set<Declaration> guarded,
  Map<Declaration, BindingInitializer> initializers,
  Declaration? command,
  Set<Declaration> integerAbi,
  Map<Declaration, Set<int>> listParameters,
  Map<Declaration, ExecutableElement> declarations,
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
  final pending = <Declaration, (ExecutableElement, List<_Kind>)>{};
  final declarations = <Declaration, ExecutableElement>{};
  final executable = entry != null;
  Declaration request(ExecutableElement e, List<_Kind> args) {
    final id = _instance(e, args);
    signatures?[id] = args.length;
    if (!services.contains(id) && !declarations.containsKey(id)) {
      declarations[id] = e;
      pending[id] = (e, args);
    }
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
    if (!types.any(_specialized)) request(e, types);
  }
  Declaration? command;
  while (pending.isNotEmpty) {
    final id = pending.keys.first;
    final (element, types) = pending.remove(id)!;
    final body = sources.build(element, executable, id, types, request);
    if (body == null) continue;
    functions.add(body);
    if (element == entry && _commandSignature(entry!)) command = id;
    if (element.enclosingElement is LibraryElement &&
        _int(element.returnType) &&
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
    declarations: declarations,
  );
}

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) {
  final member = switch (element) {
    GetterElement() => 'get:${element.displayName}',
    SetterElement() => 'set:${element.displayName}',
    _ => element.displayName,
  };
  final owner = element.enclosingElement;
  return (
    library: '${element.library.uri}',
    name: owner is InterfaceElement && element is! ConstructorElement
        ? '${owner.displayName}.$member'
        : member,
  );
}

bool _specialized(_Value? type) => switch (type) {
  _Value.object ||
  _Value.instance ||
  _Value.invocation ||
  _Value.dynamicValue => true,
  _ => false,
};

bool _hasReceiver(ExecutableElement e) =>
    e.enclosingElement is InterfaceElement && !e.isStatic ||
    e is ConstructorElement;

Declaration _instance(ExecutableElement e, List<_Kind> types) {
  final id = declarationOf(e);
  final offset = _hasReceiver(e) ? 1 : 0;
  final representations = [
    if (offset != 0) types.first.key,
    for (final (i, p) in e.formalParameters.indexed)
      if (_specialized(_valueType(p.type))) types[i + offset].key,
  ];
  return representations.isEmpty
      ? id
      : (library: id.library, name: '${id.name}<${representations.join(',')}>');
}

final class _FunctionSources(
  final Iterable<CompilationUnit> units,
  final Iterable<CompilationUnit> Function(LibraryElement)? _sdkUnits,
) {
  late final objects = _Objects(units);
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
    List<_Kind> types,
    _Request request,
  ) {
    final builder = _Builder(element, executable, request, objects);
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
      return builder.accessor(id, getter, init, binding.startsAtZero);
    }
    if (element.library.isInSdk && _read.add(element.library)) {
      for (final n in _functions(_sdkUnits?.call(element.library) ?? [])) {
        _nodes[n.declaredFragment!.element] = n;
      }
    }
    try {
      final MirFunction function;
      if (element is ConstructorElement) {
        function = builder.constructor(id, types, element);
      } else {
        final body = element.enclosingElement is InterfaceElement
            ? objects.methods[element]?.body
            : _nodes[element]?.functionExpression.body;
        if (body == null ||
            !_signature(element, executable) ||
            body.isAsynchronous ||
            body.isGenerator) {
          return null;
        }
        function = builder.build(body, id, types);
      }
      if (builder.guarded) guarded.add(id);
      return function;
    } on _OutsideSlice {
      return null;
    }
  }

  static Iterable<FunctionDeclaration> _functions(
    Iterable<CompilationUnit> units,
  ) => units.expand((u) => u.declarations.whereType<FunctionDeclaration>());
}

typedef _Request = Declaration Function(ExecutableElement, List<_Kind>);

sealed class _Kind() {
  String get key;
}

/// The value kinds this front end builds.
enum _Value() implements _Kind {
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
  instance,
  invocation,
  dynamicValue,
  symbol;

  @override
  String get key => name;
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
  if (type is DynamicType) return .dynamicValue;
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
  if (type.isDartCoreSymbol) return .symbol;
  if (type is InterfaceType && type.element is ClassElement) {
    if (!type.element.library.isInSdk && type.typeArguments.isEmpty) {
      return .instance;
    }
    if (type.element.library.isDartCore && type.element.name == 'Invocation') {
      return .invocation;
    }
  }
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
        if (_recordWidth(p.type) case final width when width != 0)
          i + (_hasReceiver(element) ? 1 : 0): width,
    },
    doubles: {
      for (final (i, p) in element.formalParameters.indexed)
        if (p.type.isDartCoreDouble) i + (_hasReceiver(element) ? 1 : 0),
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
    (const {
          _Value.integer,
          _Value.floating,
          _Value.boolean,
        }.contains(_resultKind(element)) ||
        _recordWidth(element.returnType) > 0 ||
        element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          p.isRequiredPositional &&
          (switch (_valueType(p.type)) {
            .integer ||
            .floating ||
            .record ||
            .recordCallback ||
            .instance ||
            .invocation ||
            .dynamicValue => true,
            null => false,
            _ => executable,
          }),
    );

/// A method with a broad result can use an integer result register when
/// every return in its body proves that representation, in both MIR modes.
_Value? _resultKind(ExecutableElement e) {
  final value = _valueType(e.returnType);
  if (e is MethodElement &&
      (value == _Value.object || value == _Value.dynamicValue)) {
    return _Value.integer;
  }
  return value;
}

final class const _OutsideSlice() implements Exception;

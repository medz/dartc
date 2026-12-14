import 'package:analyzer/dart/analysis/results.dart' show ResolvedLibraryResult;
import 'package:analyzer/dart/analysis/session.dart' show AnalysisSession;
import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/libraries.dart';
part 'src/entries.dart';
part 'src/builder.dart';
part 'src/bindings.dart';
part 'src/objects.dart';
part 'src/weak.dart';
part 'src/native.dart';
part 'src/invocations.dart';
part 'src/closures.dart';
part 'src/function_calls.dart';
part 'src/catches.dart';
part 'src/type_tests.dart';

/// The compiled Dart bodies and the facts discovered while building them.
typedef LibraryMir = ({
  List<MirFunction> functions,
  Set<Declaration> guarded,
  Set<Declaration> typedGuards,
  Map<Declaration, BindingInitializer> initializers,
  Declaration? command,
  Map<Declaration, AstNode> refusals,
  Set<Declaration> bridgeAbi,
  Map<Declaration, Set<int>> listParameters,
  Map<Declaration, ExecutableElement> declarations,
  Map<int, InstanceEdges> layouts,
  Map<InterfaceElement, int> classTags,
  Map<ExecutableElement, Set<FieldElement>> stores,
  Map<Declaration, TopLevelFunctionElement> managedCalls,
});

/// Builds SSA MIR directly from the resolved [units]. Functions
/// with constructs this front end does not build are left out, and
/// `refusals` holds the node where each of them stopped.
/// [scalarFunctions] receives the declarations with only numeric or
/// boolean inputs and results, including specialized parameters.
LibraryMir buildLibraryMir(
  Iterable<CompilationUnit> units, {
  TopLevelFunctionElement? entry,
  Iterable<CompilationUnit> Function(LibraryElement)? sdkUnits,
  Set<Declaration> services = const {},
  Map<Declaration, int>? signatures,
  Set<Declaration>? scalarFunctions,
}) {
  final functions = <MirFunction>[];
  final bridgeAbi = <Declaration>{};
  // Bodies whose parameters have the representations of their declarations.
  final declared = <Declaration>{};
  final listParameters = <Declaration, Set<int>>{};
  final sources = _FunctionSources(units, sdkUnits, entry);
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
    if (e is! TopLevelFunctionElement) continue;
    for (final types in sources._entries(e, executable)) {
      declared.add(request(e, types));
    }
  }
  final entryId = entry != null && _commandSignature(entry)
      ? declarationOf(entry)
      : null;
  Declaration? command;
  while (pending.isNotEmpty) {
    final id = pending.keys.first;
    final (element, types) = pending.remove(id)!;
    final body = sources.build(element, executable, id, types, request);
    if (body == null) continue;
    functions.add(body);
    _representations(id, types, element, listParameters, scalarFunctions);
    if (id == entryId) command = id;
    if (declared.contains(id) &&
        _hasBridgeAbi(element, body, sources.objects, types)) {
      bridgeAbi.add(id);
    }
  }
  return (
    functions: functions,
    guarded: sources.guarded,
    typedGuards: sources.typedGuards,
    initializers: sources.initializers,
    command: command,
    refusals: sources.refusals,
    bridgeAbi: bridgeAbi,
    listParameters: listParameters,
    declarations: declarations,
    layouts: sources.layouts,
    classTags: sources.objects.tags,
    stores: sources.stores,
    managedCalls: sources.managedCalls,
  );
}

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) {
  if (element is LocalFunctionElement) {
    final owner = _localOwner(element);
    final parent = declarationOf(owner);
    return (
      library: parent.library,
      name: '${parent.name}.closure@${element.firstFragment.offset}',
    );
  }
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

/// An ABI word can also be an address or a closure context.
void _representations(
  Declaration id,
  List<_Kind> types,
  ExecutableElement element,
  Map<Declaration, Set<int>> lists,
  Set<Declaration>? scalars,
) {
  for (final (i, type) in types.indexed) {
    if (type == _Value.stringList) (lists[id] ??= {}).add(i);
  }
  bool scalar(_Kind? type) =>
      type == _Value.integer ||
      type == _Value.boolean ||
      type == _Value.floating;
  if (scalars != null &&
      types.every(scalar) &&
      scalar(_valueType(element.returnType))) {
    scalars.add(id);
  }
}

bool _specialized(_Value? type) => switch (type) {
  _Value.object ||
  _Value.instance ||
  _Value.weakHandle ||
  _Value.invocation ||
  _Value.function ||
  _Value.dynamicValue => true,
  _ => false,
};

bool _hasReceiver(ExecutableElement e) =>
    e.enclosingElement is InterfaceElement && !e.isStatic ||
    e is ConstructorElement;

Declaration _instance(ExecutableElement e, List<_Kind> types) {
  final id = declarationOf(e);
  final offset = _hasReceiver(e) || e is LocalFunctionElement ? 1 : 0;
  if (types.contains(_Value.managed)) {
    return (library: id.library, name: '${id.name}<managed>');
  }
  final representations = [
    if (offset != 0) types.first.key,
    for (final (i, p) in e.formalParameters.indexed)
      if (_specialized(_valueType(p.type))) types[i + offset].key,
    if (types.lastOrNull case final _CatchMode mode) mode.key,
  ];
  return representations.isEmpty
      ? id
      : (library: id.library, name: '${id.name}<${representations.join(',')}>');
}

final class _FunctionSources(
  final Iterable<CompilationUnit> units,
  final Iterable<CompilationUnit> Function(LibraryElement)? _sdkUnits,
  final TopLevelFunctionElement? entry,
) {
  /// Where the building of each function that was left out stopped.
  final refusals = <Declaration, AstNode>{};

  final typeTags = <(DartType, bool), int>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  // Heap tags follow the classes. Frame closures count from zero and
  // never share a tag with a closure carrying a heap receiver.
  final _tags = <int>{};
  late final _next = [0, objects.classes.length];

  int tag({required bool heap}) {
    final i = heap ? 1 : 0;
    while (!_tags.add(_next[i])) {
      _next[i]++;
    }
    return _next[i]++;
  }

  int _traced(InstanceEdges edges) {
    final id = tag(heap: true);
    layouts[id] = edges;
    return id;
  }

  late final weakReference = _traced((
    strong: const [],
    weak: WeakFields.reference(0),
  ));
  late final expando = _traced(const (strong: [0], weak: null));
  late final property = _traced((
    strong: [propertyEntry.next],
    weak: WeakFields.property(propertyEntry.key, propertyEntry.value),
  ));
  late final finalizer = _traced((strong: [eventOwner.next], weak: null));
  late final nativeFinalizer = _traced(const (strong: [], weak: null));
  late final resource = _traced((strong: const [], weak: resourceFields));
  late final event = _traced((
    strong: [eventEntry.next, eventEntry.token],
    weak: WeakFields.event(
      eventEntry.target,
      eventEntry.detach,
      eventEntry.owner,
    ),
  ));

  final stores = <ExecutableElement, Set<FieldElement>>{};
  final managedCalls = <Declaration, TopLevelFunctionElement>{};
  late final objects = _Objects(units);
  late final closures = _Closures(this);
  late final userFunctions = _functions(units).toList();
  final guarded = <Declaration>{};
  final typedGuards = <Declaration>{};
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
    final builder = _Builder(element, executable, request, this);
    if (element.library.isInSdk && _read.add(element.library)) {
      for (final n in _functions(_sdkUnits?.call(element.library) ?? [])) {
        _nodes[n.declaredFragment!.element] = n;
      }
    }
    MirFunction function;
    try {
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
        if (variable.setter case final setter?) {
          request(setter, [_Value.integer]);
        }
        return builder.accessor(id, getter, init, binding.startsAtZero);
      }
      if (element is ConstructorElement) {
        function = builder.constructor(id, types, element);
      } else {
        final body = bodyOf(element);
        if (body == null) return null;
        if (!types.contains(_Value.managed) &&
                !signature(element, executable) ||
            body.isAsynchronous ||
            body.isGenerator) {
          refusals[id] = body.parent!;
          return null;
        }
        function = builder.build(body, id, types);
      }
    } on _Abrupt {
      function = builder._finish(id);
    } on _OutsideSlice {
      if (builder.at case final at?) refusals[id] = at;
      return null;
    }
    if (builder.guarded) guarded.add(id);
    if (builder.typedGuard) typedGuards.add(id);
    return function;
  }

  /// Whether [element] has parameters and a result this front end builds.
  bool signature(ExecutableElement element, bool executable) =>
      _signature(element, executable, resultUnused: discardsResult(element));

  /// Whether [element] is an entry point whose `dynamic` result is built as
  /// none, since nothing uses it. Calls in the program still refuse it.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20957-L20963)
  bool discardsResult(ExecutableElement element) =>
      element == entry && element.returnType is DynamicType;

  FunctionBody? bodyOf(ExecutableElement e) => switch (e) {
    LocalFunctionElement() => closures.literals[e]?.body,
    ConstructorElement() =>
      objects.of(e.enclosingElement).constructors[e]?.body,
    _ when e.enclosingElement is InterfaceElement => objects.methods[e]?.body,
    _ => _nodes[e]?.functionExpression.body,
  };

  final _nonthrowingLeaves = <ExecutableElement, bool>{};

  // These nodes lower to scalar MIR with no calls, reads of nonlocal state,
  // or operations that report an exception.
  bool nonthrowingLeaf(ExecutableElement e) =>
      _nonthrowingLeaves.putIfAbsent(e, () {
        final result = switch (bodyOf(e)) {
          ExpressionFunctionBody(:final expression) => expression,
          BlockFunctionBody(
            block: Block(statements: [ReturnStatement(:final expression)]),
          ) =>
            expression,
          _ => null,
        };
        if (result == null) return false;
        final pending = <Expression>[result];
        while (pending.isNotEmpty) {
          final node = pending.removeLast().unParenthesized;
          switch (node) {
            case IntegerLiteral() when _int(node.staticType):
            case SimpleIdentifier(element: final FormalParameterElement p)
                when p.enclosingElement == e && _int(p.type):
              break;
            case PrefixExpression(operand: IntegerLiteral(), :final operator)
                when operator.lexeme == '-' && _int(node.staticType):
              break;
            case BinaryExpression(:final leftOperand, :final rightOperand)
                when node.element?.library.isDartCore == true &&
                    _int(leftOperand.staticType) &&
                    _int(rightOperand.staticType) &&
                    const {
                      '+',
                      '-',
                      '*',
                      '==',
                      '<',
                    }.contains(node.operator.lexeme):
              pending.add(leftOperand);
              pending.add(rightOperand);
            default:
              return false;
          }
        }
        return true;
      });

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
  weakHandle,
  nativeAddress,
  nativeCallback,
  allocate,
  free,
  managed,
  invocation,
  dynamicValue,
  symbol,
  function,
  context;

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
    if (type.nullabilitySuffix == .none) {
      if (_voidPointer(type.returnType) && _int(arg)) return .allocate;
      if (type.returnType is VoidType && _voidPointer(arg)) return .free;
    }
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
  if (type is InterfaceType &&
      type.element is ClassElement &&
      !type.element.library.isInSdk &&
      type.typeArguments.isEmpty) {
    return .instance;
  }
  if (type.nullabilitySuffix != .none) return null;
  if (_ffi(type, 'NativeFinalizer')) return .weakHandle;
  if (_voidPointer(type)) return .nativeAddress;
  if (type is InterfaceType &&
      _ffi(type, 'Pointer') &&
      _nativeCallback(type.typeArguments.single)) {
    return .nativeCallback;
  }
  if (type is InterfaceType &&
      type.element.library.isDartCore &&
      const {
        'WeakReference',
        'Expando',
        'Finalizer',
      }.contains(type.element.name)) {
    return .weakHandle;
  }
  if (type.isDartCoreFunction ||
      type is FunctionType &&
          type.typeParameters.isEmpty &&
          (_int(type.returnType) ||
              type.returnType is InterfaceType &&
                  type.returnType.nullabilitySuffix == .none &&
                  _valueType(type.returnType) == _Value.instance) &&
          type.formalParameters.every((p) => _int(p.type))) {
    return .function;
  }
  if (type.isDartCoreString) return .string;
  if (type.isDartCoreInt) return .integer;
  if (type.isDartCoreDouble) return .floating;
  if (type.isDartCoreBool) return .boolean;
  if (type.isDartCoreSymbol) return .symbol;
  if (type is InterfaceType &&
      type.element is ClassElement &&
      type.element.library.isDartCore &&
      type.element.name == 'Invocation') {
    return .invocation;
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

bool _int(DartType? type) =>
    type != null && type.isDartCoreInt && type.nullabilitySuffix == .none;

bool _neverCompletes(Expression expression) =>
    expression.staticType is NeverType &&
    expression.staticType!.nullabilitySuffix == .none;

/// The parameters that hold references follow from the kinds a body was
/// specialized for: an object, or a function value whose context may be a
/// receiver or a packed receiver. Other contexts are frame addresses, which
/// the collector passes over.
CallSignature _callSignature(
  ExecutableElement element, [
  List<_Kind> parameters = const [],
]) {
  if (parameters.contains(_Value.managed)) {
    return CallSignature(
      references: {
        for (final (i, kind) in parameters.indexed)
          if (kind == _Value.managed) i,
      },
      doubles: {
        for (final (i, kind) in parameters.indexed)
          if (kind == _Value.floating) i,
      },
      returnsReference: true,
    );
  }
  final returnsDouble = element.returnType.isDartCoreDouble;
  final recordResult = _recordWidth(element.returnType);
  final references = {
    for (final (i, kind) in parameters.indexed)
      if (kind is _Instances || kind is _Functions || kind is _WeakHandle) i,
  };
  final returnsReference =
      element is! ConstructorElement &&
      const {
        _Value.instance,
        _Value.weakHandle,
      }.contains(_valueType(element.returnType));
  if (!returnsDouble &&
      recordResult == 0 &&
      references.isEmpty &&
      !returnsReference &&
      !element.formalParameters.any(
        (p) => p.type.isDartCoreDouble || p.type is RecordType,
      )) {
    return const CallSignature();
  }
  return CallSignature(
    references: references,
    returnsReference: returnsReference,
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
  final result = element.returnType;
  if (result is! VoidType && result is! DynamicType ||
      element.typeParameters.isNotEmpty) {
    return false;
  }
  return switch (element.formalParameters) {
    [] => true,
    [FormalParameterElement(isRequiredPositional: true, :final type)] =>
      _valueType(type) == .stringList,
    _ => false,
  };
}

bool _signature(
  ExecutableElement element,
  bool executable, {
  bool resultUnused = false,
}) =>
    (executable || !element.library.isInSdk) &&
    element.typeParameters.isEmpty &&
    (resultUnused ||
        const {
          _Value.integer,
          _Value.floating,
          _Value.boolean,
          _Value.instance,
          _Value.weakHandle,
        }.contains(_resultKind(element)) ||
        _recordWidth(element.returnType) > 0 ||
        _valueType(element.returnType) == _Value.function ||
        element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          (p.isRequiredPositional || _int(p.type)) &&
          (switch (_valueType(p.type)) {
            .integer ||
            .floating ||
            .record ||
            .recordCallback ||
            .instance ||
            .invocation ||
            .dynamicValue => true,
            .function => true,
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

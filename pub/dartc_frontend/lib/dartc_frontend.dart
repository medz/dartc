import 'dart:collection';
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/features.dart' show Feature;
import 'package:analyzer/dart/analysis/results.dart' show ResolvedLibraryResult;
import 'package:analyzer/dart/analysis/session.dart' show AnalysisSession;
import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart' as ast show NullLiteral;
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' show DartObject;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;

part 'src/libraries.dart';
part 'src/entries.dart';
part 'src/builder.dart';
part 'src/loops.dart';
part 'src/arguments.dart';
part 'src/bytes.dart';
part 'src/text.dart';
part 'src/bindings.dart';
part 'src/classes.dart';
part 'src/kinds.dart';
part 'src/objects.dart';
part 'src/weak.dart';
part 'src/native.dart';
part 'src/invocations.dart';
part 'src/closures.dart';
part 'src/function_calls.dart';
part 'src/general.dart';
part 'src/selectors.dart';
part 'src/variables.dart';
part 'src/dispatch.dart';
part 'src/constants.dart';
part 'src/catches.dart';
part 'src/type_tests.dart';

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
    ConstructorElement() when element.name != 'new' =>
      'new:${element.displayName}',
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
  // A general word in any position names every word, which cannot agree
  // with a name of the specialized positions alone.
  if (types.contains(_Value.managed)) {
    final keys = types.map((t) => t.key).join(',');
    return (library: id.library, name: '${id.name}<$keys>');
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

/// Requests from a command and from a separately compiled caller share
/// one queue. Each specialization enters it once, including refused bodies.
final class LibraryMir(
  final Iterable<CompilationUnit> units, {
  final TopLevelFunctionElement? entry,
  final Map<Declaration, int>? signatures,
  final Set<Declaration>? scalarFunctions,
}) {
  final _pending = Queue<(Declaration, List<_Kind>)>();
  final _constants = _Constants();
  Map<String, ConstantData> get constants => _constants.data;
  final declarations = <Declaration, ExecutableElement>{};
  final listParameters = <Declaration, Set<int>>{};
  final _declared = <Declaration>{};
  final _external = <Declaration, ExecutableElement>{};

  /// Traced closure environments. Their slots have no user-visible accessors.
  Iterable<int> get captureTags => _closures._environments.values;
  Map<InterfaceElement, int> get classTags => _objects.tags;

  final _requested = <(Declaration, bool)>{};

  /// Has this specialization already been requested with the shared ABI?
  bool sharedBody(Declaration id) => _requested.contains((id, false));

  /// A closed command requests no other public entries.
  Stream<MirFunction> command() {
    final main = entry!;
    if (!_commandSignature(main)) return const Stream.empty();
    final kinds = _declaredKinds(main, _objects);
    if (kinds == null) return const Stream.empty();
    _closed = true;
    _request(main, kinds);
    return _buildPending();
  }

  /// Every public entry, for a program that the other compiler joins.
  Stream<MirFunction> library() {
    _closed = false;
    for (final variable
        in _variables.keys.whereType<TopLevelVariableElement>()) {
      final getter = variable.getter;
      if (!variable.isConst && getter != null && _binding(getter)) {
        _request(getter, []);
      }
    }
    for (final e in [
      for (final node in _userFunctions) node.declaredFragment!.element,
      ..._objects.methods.keys,
    ]) {
      for (final types in _entries(e, entry != null)) {
        _declared.add(_request(e, types));
      }
    }
    return _buildPending();
  }

  /// Only the entry built for the full declared domain can accept a call
  /// from outside. A specialization may still call out with those same words.
  ExecutableElement? entryOf(Declaration id) =>
      _declared.contains(id) ? _external[id] : null;

  /// The source declaration of a call with externally usable arguments
  /// and result. Hidden parameters and local representations have no entry.
  ExecutableElement? targetOf(Declaration id) => _external[id];

  /// Whether this is a closed command, whose general words all have layouts
  /// that the front end chose.
  var _closed = false;

  /// The classes whose instances can be general words in a closed program.
  final _generalClasses = <_Class>{};
  final _generalScalars = <Scalar>{};
  final _generalCalls = <Declaration, (Declaration, int)>{};
  int get _domainSize => _generalClasses.length + _generalScalars.length;

  /// Dispatchers cover the general classes once the queue is empty. A
  /// dispatcher can request bodies that make more classes general, which
  /// only happens finitely often, so building them again ends.
  Stream<MirFunction> _buildPending() async* {
    final dispatchers = <Declaration>{};
    while (true) {
      while (_pending.isNotEmpty) {
        final (id, types) = _pending.removeFirst();
        final element = declarations[id]!;
        final body = _build(element, entry != null, id, types, _request);
        if (body == null) continue;
        dispatchers.addAll(body.callees.where(_generalCalls.containsKey));
        yield body;
      }
      final domain = _domainSize, needed = dispatchers.length;
      final built = [for (final id in dispatchers) ?_dispatcher(id)];
      for (final body in built) {
        dispatchers.addAll(body.callees.where(_generalCalls.containsKey));
      }
      if (_pending.isEmpty &&
          domain == _domainSize &&
          needed == dispatchers.length) {
        yield* Stream.fromIterable(built);
        return;
      }
    }
  }

  /// Where the building of each function that was left out stopped.
  final refusals = <Declaration, AstNode>{};

  final _typeTags = <(DartType, bool), int>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  // Heap tags follow the classes. Frame closures count from zero and
  // never share a tag with a closure carrying a heap receiver.
  final _tags = <int>{};
  late final _next = [0, _objects.classes.length];

  int _tag({required bool heap}) {
    final i = heap ? 1 : 0;
    while (!_tags.add(_next[i])) {
      _next[i]++;
    }
    return _next[i]++;
  }

  int _traced(InstanceEdges edges) {
    final id = _tag(heap: true);
    layouts[id] = edges;
    return id;
  }

  Declaration? _print;

  /// A native integer that must reach a public Object parameter. The client
  /// supplies the class identity. Its only payload is the full signed word.
  late final integerTag = _traced((strong: const [], weak: null));

  /// The tags of general values, assigned when a body first needs one.
  GeneralTags? get generalTags => _general;
  GeneralTags? _general;
  GeneralTags get _generalTags => _general ??= (
    none: _tag(heap: true),
    integer: integerTag,
    boolean: _tag(heap: true),
    floating: _traced((strong: const [], weak: null)),
    narrow: _tag(heap: true),
    wide: _tag(heap: true),
  );

  /// A call on a public library declaration is resolved by its owner. A
  /// closed command still has to supply every service it actually uses.
  Declaration _libraryCall(ExecutableElement target, AstNode at) {
    final id = declarationOf(target);
    signatures?[id] = target.formalParameters.length;
    _external[id] = target;
    refusals.putIfAbsent(id, () => at);
    return id;
  }

  late final _byteList = _tag(heap: true);
  late final _weakReference = _traced((
    strong: const [],
    weak: WeakFields.reference(0),
  ));
  late final _property = _traced((
    strong: [propertyEntry.next],
    weak: WeakFields.property(propertyEntry.key, propertyEntry.value),
  ));
  late final _finalizer = _traced((strong: [eventOwner.next], weak: null));
  late final _nativeFinalizer = _traced(const (strong: [], weak: null));
  late final _resource = _traced((strong: const [], weak: resourceFields));
  late final _event = _traced((
    strong: [eventEntry.next, eventEntry.token],
    weak: WeakFields.event(
      eventEntry.target,
      eventEntry.detach,
      eventEntry.owner,
    ),
  ));

  final stores = <ExecutableElement, Set<FieldElement>>{};
  late final _privateObjects = _Objects(units, newTag: () => _tag(heap: true));
  late final _publicObjects = _Objects(units);
  _Objects get _objects => _closed ? _privateObjects : _publicObjects;
  late final _closures = _Closures(this);
  late final _userFunctions = _functions(units).toList();
  final guarded = <Declaration>{};
  final typedGuards = <Declaration>{};
  late final initializers = {
    for (final MapEntry(key: variable, value: node) in _variables.entries)
      if (variable is TopLevelVariableElement &&
          !variable.isConst &&
          _int(variable.type))
        if (node.initializer case final init?)
          declarationOf(variable.getter!): BindingInitializer(variable, init),
  };
  late final _variables = {
    for (final unit in units)
      for (final group
          in unit.declarations.whereType<TopLevelVariableDeclaration>())
        for (final v in group.variables.variables)
          v.declaredFragment!.element: v,
  };
  late final _nodes = {
    for (final n in _userFunctions) n.declaredFragment!.element: n,
  };

  MirFunction? _build(
    ExecutableElement element,
    bool executable,
    Declaration id,
    List<_Kind> types,
    _Request request,
  ) {
    final builder = _Builder(element, executable, request, this);
    MirFunction function;
    try {
      if (element
          case PropertyAccessorElement(
            isOriginVariable: true,
            variable: final TopLevelVariableElement variable,
          )
          when _int(variable.type)) {
        final init = _variables[variable]?.initializer;
        if (init == null) return null;
        final getter = declarationOf(variable.getter!);
        final binding = initializers[getter];
        if (binding == null) return null;
        request(variable.getter!, []);
        if (variable.setter case final setter?) {
          request(setter, [_Value.integer]);
        }
        return builder.accessor(id, getter, init, binding.constant == null);
      }
      if (element is ConstructorElement) {
        function = builder.constructor(id, types, element);
      } else {
        final body = _bodyOf(element);
        if (body == null) return null;
        if (!types.contains(_Value.managed) &&
                !_canBuild(element, executable) ||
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
  bool _canBuild(ExecutableElement element, bool executable) =>
      _signature(element, executable, resultUnused: _discardsResult(element));

  /// Whether [element] is an entry point whose `dynamic` result is built as
  /// none, since nothing uses it. Calls in the program still refuse it.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20957-L20963)
  bool _discardsResult(ExecutableElement element) =>
      element == entry && element.returnType is DynamicType;

  FunctionBody? _bodyOf(ExecutableElement e) => switch (e) {
    LocalFunctionElement() => _closures.literals[e]?.body,
    ConstructorElement() =>
      _objects.of(e.enclosingElement).constructors[e]?.body,
    _ when e.enclosingElement is InterfaceElement => _objects.methods[e]?.body,
    _ => _nodes[e]?.functionExpression.body,
  };

  final _nonthrowingLeaves = <ExecutableElement, bool>{};

  // These nodes lower to scalar MIR with no calls, reads of nonlocal state,
  // or operations that report an exception.
  bool _nonthrowingLeaf(ExecutableElement e) =>
      _nonthrowingLeaves.putIfAbsent(e, () {
        final result = switch (_bodyOf(e)) {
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

/// The parameters that hold references follow from the kinds a body was
/// specialized for: an object, or a function value whose context may be a
/// receiver or a packed receiver. Other contexts are frame addresses, which
/// the collector passes over.
CallSignature _callSignature(
  ExecutableElement element,
  List<_Kind> parameters, {
  required bool closed,
}) {
  // An open entry for general words returns its declared representation.
  final open = !closed && parameters.contains(_Value.managed);
  final references = {
    for (final (i, kind) in parameters.indexed)
      if (_referenceKind(kind) ||
          kind is _Invocation && kind.references.isNotEmpty ||
          kind == _Value.heapContext ||
          kind is _Functions ||
          kind is _WeakHandle ||
          kind == _Value.string)
        i,
  };
  final doubles = {
    for (final (i, kind) in parameters.indexed)
      if (kind == _Value.floating) i,
  };
  if (open) {
    return CallSignature(
      references: references,
      doubles: doubles,
      returnsDouble: _representation(element.returnType) == .floating,
      returnsReference: _representation(element.returnType) == .managed,
    );
  }
  final returnsDouble = _valueType(element.returnType) == _Value.floating;
  final recordResult = _recordWidth(element.returnType);
  final returnsReference =
      element is! ConstructorElement &&
      (element.returnType is VoidType ||
          _referenceResult(_resultKind(element, closed: closed)) ||
          _valueType(element.returnType) == _Value.function &&
              parameters.contains(_Value.heapContext));
  final recordParameters = {
    for (final (i, p) in element.formalParameters.indexed)
      if (_recordWidth(p.type) case final width when width != 0)
        i + (_hasReceiver(element) ? 1 : 0): width,
  };
  if (!returnsDouble &&
      recordResult == 0 &&
      references.isEmpty &&
      !returnsReference &&
      doubles.isEmpty &&
      recordParameters.isEmpty) {
    return const CallSignature();
  }
  return CallSignature(
    references: references,
    returnsReference: returnsReference,
    returnsDouble: returnsDouble,
    recordResult: recordResult,
    recordParameters: recordParameters,
    doubles: doubles,
  );
}

/// A kind whose word is a reference or a general value.
bool _referenceKind(_Kind kind) => kind is _Instances || kind == _Value.managed;

/// Results returned as one traced word.
bool _referenceResult(_Value? kind) => switch (kind) {
  _Value.instance ||
  _Value.weakHandle ||
  _Value.string ||
  _Value.nullValue ||
  _Value.managed ||
  _Value.object ||
  _Value.dynamicValue => true,
  _ => false,
};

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
        executable && _referenceResult(_resultKind(element)) ||
        _recordWidth(element.returnType) > 0 ||
        _valueType(element.returnType) == _Value.function ||
        element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          (p.isRequired ||
              executable ||
              _int(p.type) ||
              _valueType(p.type) == .boolean) &&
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

/// The word [e] returns. A closed program returns a general word for a
/// type with no single representation.
_Value? _resultKind(ExecutableElement e, {bool closed = false}) {
  final value = _valueType(e.returnType);
  if (closed && (value == _Value.object || value == _Value.dynamicValue)) {
    return _Value.managed;
  }
  if (e is MethodElement &&
      (value == _Value.object || value == _Value.dynamicValue)) {
    return _Value.integer;
  }
  return value;
}

final class const _OutsideSlice() implements Exception;

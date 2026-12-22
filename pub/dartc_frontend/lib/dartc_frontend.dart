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
import 'package:dartc_sources/types.dart';

part 'src/libraries.dart';
part 'src/primitives.dart';
part 'src/reasons.dart';
part 'src/values.dart';
part 'src/representation.dart';
part 'src/conversions.dart';
part 'src/builder.dart';
part 'src/statements.dart';
part 'src/expressions.dart';
part 'src/operators.dart';
part 'src/loops.dart';
part 'src/arguments.dart';
part 'src/stopwatch.dart';
part 'src/bytes.dart';
part 'src/lists.dart';
part 'src/text.dart';
part 'src/strings.dart';
part 'src/places.dart';
part 'src/variables.dart';
part 'src/late.dart';
part 'src/bindings.dart';
part 'src/routines.dart';
part 'src/classes.dart';
part 'src/objects.dart';
part 'src/constructors.dart';
part 'src/weak.dart';
part 'src/native.dart';
part 'src/callbacks.dart';
part 'src/foreign.dart';
part 'src/invocations.dart';
part 'src/closures.dart';
part 'src/function_values.dart';
part 'src/function_calls.dart';
part 'src/math.dart';
part 'src/dispatch.dart';
part 'src/constants.dart';
part 'src/catches.dart';
part 'src/type_tests.dart';
part 'src/records.dart';
part 'src/patterns.dart';
part 'src/switches.dart';
part 'src/cascades.dart';
part 'src/asserts.dart';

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

bool _hasReceiver(ExecutableElement e) =>
    e.enclosingElement is InterfaceElement && !e.isStatic;

/// The bodies that a command or a C library reaches, and no others. Each
/// specialization enters the queue once, including refused bodies.
final class LibraryMir(
  final Iterable<CompilationUnit> units, {
  final StandardSources? standard,
  final TopLevelFunctionElement? entry,
  final ForeignTypes? foreign,
  final Map<Declaration, int>? signatures,
  final Set<Declaration>? scalarFunctions,
  final bool checksAssertions = false,
}) {
  final _pending = Queue<(Declaration, _Routine, List<_Kind>)>();
  final _callbacks = <Declaration, _Callback>{};
  int get callbackCount => _callbacks.length;
  int get callbackWords => _closures.plan(_Routine(entry!)).size;
  ({Declaration sender, Declaration body})? get singleListener {
    final action = _callbacks.values.where((c) => c.listener).singleOrNull;
    return action == null ? null : (sender: action.pointer, body: action.body);
  }

  final _constants = _Constants();
  Map<String, ConstantData> get constants => _constants.data;
  final declarations = <Declaration, ExecutableElement>{};
  final listParameters = <Declaration, Set<int>>{};

  /// Traced closure environments. Their slots have no user-visible accessors.

  /// The instances of generic functions that are asked for, each with the
  /// one that first did so.
  final _origins = <Declaration, (_Routine, Declaration?)>{};

  Declaration _request(
    _Routine routine,
    List<_Kind> kinds, [
    Declaration? origin,
  ]) {
    final id = _instance(routine, kinds);
    if (!_origins.containsKey(id)) {
      if (_grows(routine, origin)) throw const _OutsideSlice();
      _origins[id] = (routine, origin);
      declarations[id] = routine.element;
      _represent(id, routine, kinds);
      _pending.add((id, routine, kinds));
    }
    return id;
  }

  /// Whether [routine] comes from an instance of itself whose type arguments
  /// it holds inside larger ones. An endless chain of instances always
  /// reaches such a pair.
  bool _grows(_Routine routine, Declaration? origin) {
    if (routine.types.isEmpty) return false;
    final size = routine.types.fold(0, (n, t) => n + _typeSize(t));
    for (var from = origin; from != null;) {
      final (earlier, next) = _origins[from]!;
      if (earlier.element == routine.element &&
          earlier.types.fold(0, (n, t) => n + _typeSize(t)) < size &&
          earlier.types.indexed.every(
            (t) => _embeds(t.$2, routine.types[t.$1]),
          )) {
        return true;
      }
      from = next;
    }
    return false;
  }

  /// A lane can also be an address or a closure context.
  void _represent(Declaration id, _Routine routine, List<_Kind> types) {
    var lane = 0;
    for (final type in types) {
      if (type == _Value.stringList) (listParameters[id] ??= {}).add(lane);
      lane += type.lanes.length;
    }
    signatures?[id] = lane;
    bool scalar(_Kind? type) =>
        type == _Value.integer ||
        type == _Value.boolean ||
        type == _Value.floating;
    if (types.every(scalar) && scalar(_resultOf(routine))) {
      scalarFunctions?.add(id);
    }
  }

  Declaration _instance(_Routine routine, List<_Kind> types) {
    final id = routine.declaration, offset = routine.offset;
    // A general word in any position names every word, which cannot agree
    // with a name of the specialized positions alone.
    if (types.contains(_Value.managed)) {
      final keys = types.map((t) => t.key).join(',');
      return (library: id.library, name: '${id.name}<$keys>');
    }
    final facts = [
      if (offset != 0) types.first.key,
      if (!routine.isBody)
        for (final (i, p) in routine.element.formalParameters.indexed)
          if (_specializes(_declared(routine.typeOf(p))!) &&
              types[i + offset] != _Value.stringList)
            types[i + offset].key,
      if (types.lastOrNull case final _CatchMode mode) mode.key,
    ];
    return facts.isEmpty
        ? id
        : (library: id.library, name: '${id.name}<${facts.join(',')}>');
  }

  /// What [entry] reaches.
  Stream<MirFunction> command() {
    final main = entry!;
    final kinds = _commandSignature(main) ? _entryKinds(main) : null;
    if (kinds == null) {
      refusals[declarationOf(main)] = _signatureFault(main);
      return const Stream.empty();
    }
    _request(_Routine(main), kinds);
    return _buildPending();
  }

  /// What the C entries of a library, [exports], reach.
  Stream<MirFunction> library(Set<ExecutableElement> exports) {
    for (final e in exports) {
      final kinds = _entryKinds(e);
      if (kinds == null) {
        refusals[declarationOf(e)] = _signatureFault(e);
      } else {
        _request(_Routine(e), kinds);
      }
    }
    return _buildPending(exports);
  }

  /// The instances that can be general words.
  _Instances _generalInstances = _Instances(const []);
  final _generalScalars = <Scalar>{};
  final _deferred = <Declaration, _Deferred>{};
  Object get _domain =>
      (_generalInstances, _generalScalars.length, _objects.created.length);

  /// Deferred functions cover all classes once the queue is empty. Building
  /// one can request bodies that create more, which only happens finitely
  /// often, so building them again ends.
  Stream<MirFunction> _buildPending([
    Set<ExecutableElement> exports = const {},
  ]) async* {
    final needed = <Declaration>{};
    while (true) {
      while (_pending.isNotEmpty) {
        final (id, routine, types) = _pending.removeFirst();
        for (final library in routine.sources) {
          await _declarations.read(library);
        }
        final exported = exports.contains(routine.element);
        final body = _build(routine, id, types, exported);
        if (body == null) continue;
        needed.addAll(body.callees.where(_deferred.containsKey));
        yield body;
      }
      final domain = _domain, count = needed.length;
      final built = [for (final id in needed) ?_complete(id)];
      for (final body in built) {
        needed.addAll(body.callees.where(_deferred.containsKey));
      }
      if (_pending.isEmpty && domain == _domain && count == needed.length) {
        yield* Stream.fromIterable(built);
        yield* Stream.fromIterable(_listGrowth.map(_growth));
        for (final action in _callbacks.values) {
          if (action.listener) yield action.sender();
        }
        return;
      }
    }
  }

  /// Where the building of each function that was left out stopped.
  final refusals = <Declaration, AstNode>{};

  /// Where the program first asked for each declaration that it uses.
  final uses = <Declaration, AstNode>{};

  final _typeTags = <(DartType, bool), int>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  // Heap tags follow the classes. Frame closures count from zero and
  // never share a tag with a closure carrying a heap receiver.
  final _tags = <int>{};
  late final _next = [0, _objects.elements.length];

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

  /// The tags of general values, assigned when a body first needs one.
  GeneralTags? get generalTags => _general;
  GeneralTags? _general;
  GeneralTags get _generalTags => _general ??= (
    none: _tag(heap: true),
    integer: _traced((strong: const [], weak: null)),
    boolean: _tag(heap: true),
    floating: _traced((strong: const [], weak: null)),
    narrow: _tag(heap: true),
    wide: _tag(heap: true),
  );

  late final _byteList = _tag(heap: true);
  late final _ListTags _listTags = (
    fixed: _tag(heap: true),
    growable: _tag(heap: true),
    unmodifiable: _tag(heap: true),
    references: _tag(heap: true),
    words: _tag(heap: true),
  );

  /// The storage that some growable list has to grow.
  final _listGrowth = <_Elements>{};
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

  late final _objects = _Objects(this);
  late final _closures = _Closures(this);
  late final _declarations = _Declarations(units, standard);
  final guarded = <Declaration>{};

  /// The getters of variables that some try statement reads.
  final caughtGetters = <Declaration>{};

  /// The library and static variables that bodies use, by getter.
  final variables = <Declaration, LibraryVariable>{};

  MirFunction? _build(
    _Routine routine,
    Declaration id,
    List<_Kind> types,
    bool exported,
  ) {
    final element = routine.element;
    final builder = _Builder(routine, this, origin: id);
    builder._callback = _callbacks[id];
    MirFunction function;
    try {
      if (element
          case PropertyAccessorElement(isOriginVariable: true, :final variable)
          when _nonlocal(variable) || variable.isLate) {
        return builder.accessor(id, types, variable);
      }
      if (element is ConstructorElement && !element.isFactory) {
        function = routine.isBody
            ? builder.constructorBody(id, types)
            : builder.constructor(id, types);
      } else {
        final body = _bodyOf(element);
        if (body == null) return null;
        if (!exported && !_canBuild(routine) ||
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
    if (builder._nativeResults case final results?) {
      final areas = <ValueId, NewCells>{};
      if (_overwrittenView(function, results.keys, areas) case final at?) {
        refusals[id] = results[at]!;
        return null;
      }
      if (areas.isNotEmpty) function = _reserveAreas(function, areas);
    }
    if (builder.guarded) guarded.add(id);
    return function;
  }

  /// Whether [element] has parameters and a result this front end builds.
  bool _canBuild(_Routine routine) =>
      _supports(routine, resultUnused: _discardsResult(routine.element));

  /// Whether [element] is an entry point whose `dynamic` result is built as
  /// none, since nothing uses it. Calls in the program still refuse it.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20957-L20963)
  bool _discardsResult(ExecutableElement element) =>
      element == entry && element.returnType is DynamicType;

  /// All the code of a function, method or factory. A generative constructor
  /// has none here, since it also runs initializers and a superconstructor.
  FunctionBody? _bodyOf(ExecutableElement e) => switch (e) {
    LocalFunctionElement() => _closures.literals[e]?.body,
    ConstructorElement() =>
      e.isFactory ? _declarations.constructors[e]?.body : null,
    _ when e.enclosingElement is InterfaceElement =>
      _declarations.methods[e]?.body,
    _ => _declarations.functions[e]?.functionExpression.body,
  };

  final _nonthrowingLeaves = <ExecutableElement, bool>{};

  bool _localInt(Element? variable, ExecutableElement owner) =>
      variable is VariableElement &&
      variable is LocalElement &&
      variable.enclosingElement == owner &&
      !variable.isLate &&
      _int(variable.type);

  // These nodes lower to scalar MIR with no calls, reads of nonlocal state,
  // or operations that report an exception.
  bool _nonthrowingLeaf(ExecutableElement e) =>
      _nonthrowingLeaves.putIfAbsent(e, () {
        final body = _bodyOf(e);
        if (body == null ||
            e.typeParameters.isNotEmpty ||
            body.isAsynchronous ||
            body.isGenerator)
          return false;
        bool local(Element? v) => _localInt(v, e);
        // A loop of local word operations needs no exception output area.
        // This establishes no bound on its work. Scalar scheduling separately
        // proves termination and independence on the emitted MIR.
        final pending = <AstNode>[body];
        while (pending.isNotEmpty) {
          final node = pending.removeLast();
          switch (node) {
            case ExpressionFunctionBody(:final expression) ||
                ReturnStatement(expression: final expression?) ||
                ExpressionStatement(:final expression) ||
                ParenthesizedExpression(:final expression):
              pending.add(expression);
            case BlockFunctionBody(:final block):
              pending.add(block);
            case Block(:final statements):
              pending.addAll(statements);
            case VariableDeclarationStatement(:final variables):
              pending.add(variables);
            case VariableDeclarationList(:final variables, isLate: false):
              for (final variable in variables) {
                if (!local(variable.declaredFragment?.element) ||
                    variable.initializer == null) {
                  return false;
                }
                pending.add(variable.initializer!);
              }
            case ForStatement(
              forLoopParts: ForPartsWithDeclarations(
                :final variables,
                condition: final test?,
                :final updaters,
              ),
              :final body,
            ):
              pending.addAll([variables, test, ...updaters, body]);
            case AssignmentExpression(
                  leftHandSide: SimpleIdentifier(),
                  :final rightHandSide,
                )
                when node.operator.lexeme == '=' && local(node.writeElement):
              pending.add(rightHandSide);
            case PostfixExpression(operand: SimpleIdentifier())
                when local(node.writeElement) &&
                    const {'++', '--'}.contains(node.operator.lexeme):
            case IntegerLiteral() when _int(node.staticType):
            case SimpleIdentifier(:final element) when local(element):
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
                      '&',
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
}

final class const _OutsideSlice() implements Exception;

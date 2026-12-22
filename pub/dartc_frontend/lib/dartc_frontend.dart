import 'dart:collection';
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/results.dart' show ResolvedLibraryResult;
import 'package:analyzer/dart/analysis/session.dart' show AnalysisSession;
import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart'
    as ast
    show FunctionReference, NullLiteral;
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' show DartObject;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;
import 'package:dartc_sources/types.dart';

part 'src/instances.dart';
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
part 'src/collection_patterns.dart';
part 'src/collections.dart';
part 'src/storages.dart';
part 'src/tables.dart';
part 'src/text.dart';
part 'src/places.dart';
part 'src/variables.dart';
part 'src/late.dart';
part 'src/extensions.dart';
part 'src/bindings.dart';
part 'src/routines.dart';
part 'src/classes.dart';
part 'src/objects.dart';
part 'src/constructors.dart';
part 'src/weak.dart';
part 'src/callbacks.dart';
part 'src/callees.dart';
part 'src/foreign.dart';
part 'src/invocations.dart';
part 'src/closures.dart';
part 'src/function_values.dart';
part 'src/function_calls.dart';
part 'src/function_apply.dart';
part 'src/messages.dart';
part 'src/deferred.dart';
part 'src/deferred_imports.dart';
part 'src/dispatch.dart';
part 'src/families.dart';
part 'src/runtime_types.dart';
part 'src/constants.dart';
part 'src/catches.dart';
part 'src/traces.dart';
part 'src/type_tests.dart';
part 'src/records.dart';
part 'src/patterns.dart';
part 'src/streams.dart';
part 'src/suspensions.dart';
part 'src/switches.dart';
part 'src/cascades.dart';
part 'src/asserts.dart';

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) {
  if (element is LocalFunctionElement) {
    final owner = _localOwner(element);
    final parent = declarationOf(
      owner is PropertyInducingElement
          ? owner.getter!
          : owner as ExecutableElement,
    );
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
  return (
    library: '${element.library.uri}',
    name: switch (element.enclosingElement) {
      final InterfaceElement owner when element is! ConstructorElement =>
        '${owner.displayName}.$member',
      ExtensionElement(:final library) && final owner =>
        'extension${library.extensions.indexOf(owner)}.$member',
      _ => member,
    },
  );
}

bool _hasReceiver(ExecutableElement e) =>
    e.enclosingElement is InstanceElement && !e.isStatic;

/// The bodies that a command or a C library reaches, and no others. Each
/// specialization enters the queue once, including refused bodies.
final class LibraryMir(
  final Iterable<CompilationUnit> units, {

  /// What the program is compiled for.
  required final ({bool isDarwin, bool isMobile, bool isWindows, bool isArm64})
  machine,
  final StandardSources? standard,
  final TopLevelFunctionElement? entry,
  final ForeignTypes? foreign,
  final Map<Declaration, int>? signatures,
  final Set<Declaration>? scalarFunctions,
  final bool checksAssertions = false,
}) {
  final _pending = Queue<_Instance>();

  /// The functions that are asked for.
  final _instances = <Declaration, _Instance>{};

  /// The functions that print to standard output without asking the library,
  /// which holds until the program changes where `print` sends its lines.
  final _printing = <_Instance>{};
  bool _redirectsPrint = false;

  void _redirectPrint() {
    if (_redirectsPrint) return;
    _redirectsPrint = true;
    _printing.forEach(_wait);
  }

  /// The parts of the functions that can suspend.
  final _parts = <Declaration, _Part>{};

  /// The class tags of their calls.
  final _activationTags = <Declaration, int>{};

  /// The C entries whose result C takes as an address.
  final _lending = <Declaration>{};

  /// How C calls the functions that it gets the addresses of.
  final entries =
      <Declaration, ({ForeignPrototype prototype, EntryIsolate isolate})>{};

  final _constants = _Constants();

  /// The variable of each deferred import, by its prefix.
  final _imports = <PrefixElement, Declaration>{};
  Map<String, ConstantData> get constants => _constants.data;
  final declarations = <Declaration, ExecutableElement>{};

  /// What [entry] reaches.
  Stream<MirFunction> command() {
    final main = _Routine(entry!, const []);
    if (_commandSignature(entry!)) {
      _request(main, _entryKinds(entry!)!);
      return _buildPending();
    }
    final takesAny = entry!.formalParameters.any((p) => p.isPositional);
    _deferred[start!] = _Deferred(
      main,
      [if (takesAny) _Value.arguments],
      _Value.nullValue,
      (f, given) => f._callMain(given),
    );
    return _buildPending(const {}, {start!});
  }

  /// What the C entries of a library, [exports], reach.
  Stream<MirFunction> library(Set<ExecutableElement> exports) {
    for (final e in exports) {
      final kinds = _entryKinds(e);
      if (kinds == null) {
        refusals[declarationOf(e)] = _signatureFault(e);
      } else {
        final routine = _Routine(e, const []);
        if (_isForeignObject(e.returnType)) _lending.add(routine.declaration);
        _request(routine, kinds);
      }
    }
    return _buildPending(exports);
  }

  /// The instances that can be general words.
  _Instances _generalInstances = _Instances(const []);
  final _generalKinds = <_Instances>{};

  /// Adds the instances of [kind] to those that can be general words.
  void _makeGeneral(_Instances kind) {
    if (_generalKinds.add(kind)) {
      _generalInstances = _generalInstances.union(kind.nonNull);
    }
  }

  final _generalScalars = <Scalar>{};
  final _deferred = <Declaration, _Deferred>{};

  /// The shapes of the records that can be general words, each with its tag.
  final _records = <String, ({_Record kind, int tag})>{};

  /// The answers of [_limitsOf].
  final _limits = <_Routine, List<_Kind?>>{};

  /// The answers of [_isCalled].
  final _called = <FormalParameterElement, bool>{};

  /// What the deferred function being built has asked so far.
  List<_Answer>? _asked;

  /// What runs the work that a library schedules, if it does so at all.
  Declaration? eventLoop;

  /// Deferred functions cover all classes once the queue is empty. Building
  /// one can request bodies that create more, which only happens finitely
  /// often, so building them again ends.
  Stream<MirFunction> _buildPending([
    Set<ExecutableElement> exports = const {},
    Set<Declaration> roots = const {},
  ]) async* {
    final called = {...roots};
    while (true) {
      while (_pending.isNotEmpty) {
        final instance = _pending.removeFirst()..waits = false;
        final routine = instance.routine;
        for (final library in routine.sources) {
          await _declarations.read(library);
        }
        final exported = exports.contains(routine.element);
        refusals.remove(instance.id);
        final body = instance.body = _build(instance, exported);
        called.addAll(body?.callees ?? const {});
      }
      if (_completeAll(called)) continue;
      if (exports.isNotEmpty && eventLoop == null && _schedules) {
        eventLoop = _request(_objects.ownFunction(_eventLoop, const []), []);
        continue;
      }
      for (final instance in _instances.values) {
        if (instance.body case final body?) yield body;
      }
      for (final id in called) {
        if (_deferred[id]?.body case final body?) yield body;
      }
      return;
    }
  }

  /// Where the building of each function that was left out stopped.
  final refusals = <Declaration, AstNode>{};

  /// Where the program first asked for each declaration that it uses.
  final uses = <Declaration, AstNode>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  /// The fields of each class that borrow an address, as [_borrowedLanes].
  final _borrowed = <int, int>{};
  final _unsendable = <InterfaceElement, bool>{};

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

  int _traced(InstanceEdges edges, {int borrowed = 0}) {
    final id = _tag(heap: true);
    layouts[id] = edges;
    _borrowed[id] = borrowed;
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
  late final _references = _tag(heap: true);
  late final _words = _tag(heap: true);

  late final _objects = _Objects(this);
  late final _closures = _Closures(this);
  late final _declarations = _Declarations(units, standard);
  late final _failures = _Failures(this);

  /// The text of the error object that a failed check throws, and the symbol
  /// of the constant for it, by the function that makes the object.
  Map<Declaration, ({String text, String symbol})> get failures =>
      _failures.made;

  /// Whether some code can read the trace of a throw.
  bool readsTraces = false;

  /// Whether C has functions for handles, which can also throw.
  bool servesHandles = false;

  /// Whether C can send objects to a port.
  bool receivesFromC = false;

  /// Whether each isolate has what others keep at one place for the process.
  bool startsIsolates = false;

  /// The names of the program's functions, if some code asks for them, and
  /// the one that their addresses count from, if some code looks one up.
  ({Declaration? base, Map<Declaration, String> names})? get labels =>
      _readsNames
      ? (
          base: _namesBase,
          names: {
            for (final MapEntry(:key, :value) in declarations.entries)
              key: _label(value),
          },
        )
      : null;
  bool _readsNames = false;
  Declaration? _namesBase;

  /// The object for each type that a program has as a value, by its key.
  final _runtimeTypes = <String, _Word>{};

  /// The library and static variables that bodies use, by getter.
  final variables = <Declaration, LibraryVariable>{};

  MirFunction? _build(_Instance instance, bool exported) {
    final _Instance(:id, :routine, kinds: types) = instance;
    final element = routine.element;
    final builder = _Builder(routine, this, origin: id);
    MirFunction function;
    try {
      if (element
          case PropertyAccessorElement(isOriginVariable: true, :final variable)
          when _nonlocal(variable) || variable.isLate) {
        return builder.accessor(id, types, variable);
      }
      if (element is ConstructorElement &&
          (!element.isFactory || element.redirectedConstructor != null)) {
        function = routine.isBody
            ? builder.constructorBody(id, types)
            : builder.constructor(id, types);
      } else {
        final body = _bodyOf(element);
        if (body == null) return null;
        if (!exported && !_canBuild(routine, id)) {
          refusals[id] = body.parent!;
          return null;
        }
        function = switch (body) {
          FunctionBody(isAsynchronous: true, isGenerator: true) =>
            builder.asynchronousGenerator(body, id, types),
          FunctionBody(isAsynchronous: true) => builder.asynchronous(
            body,
            id,
            types,
          ),
          FunctionBody(isGenerator: true) => builder.generator(body, id, types),
          _ => builder.build(body, id, types),
        };
      }
    } on _Abrupt {
      function = builder._finish(id);
    } on _OutsideSlice {
      if (builder.at case final at?) refusals[id] = at;
      return null;
    }
    if (builder._prints) _printing.add(instance);
    return function;
  }

  /// Whether [element] has parameters and a result this front end builds.
  bool _canBuild(_Routine routine, Declaration id) =>
      _supports(routine, resultUnused: id == start);

  /// The function that the process enters. Nothing uses its result, and what
  /// it scheduled runs before it returns.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20957-L20963)
  late final start = switch (entry) {
    null => null,
    final main when _commandSignature(main) => declarationOf(main),
    _ => (library: 'dartc:runtime', name: 'main'),
  };

  /// All the code of a function, method or factory. A generative constructor
  /// has none here, since it also runs initializers and a superconstructor.
  FunctionBody? _bodyOf(ExecutableElement e) => switch (e) {
    LocalFunctionElement() => _closures.literals[e]?.body,
    ConstructorElement() =>
      e.isFactory ? _declarations.constructors[e]?.body : null,
    _ when e.enclosingElement is InstanceElement =>
      _declarations.methods[e]?.body,
    _ => _declarations.functions[e]?.functionExpression.body,
  };
}

final class const _OutsideSlice() implements Exception;

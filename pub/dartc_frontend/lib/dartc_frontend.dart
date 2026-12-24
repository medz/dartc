/// Translates the functions of a resolved program to MIR, each once for the
/// representations that reach it.
library;

import 'dart:collection';
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart'
    hide Declaration, NullLiteral, StringLiteral, FunctionReference;
import 'package:analyzer/dart/ast/ast.dart'
    as ast
    show FunctionReference, NullLiteral, StringLiteral;
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/constant/value.dart' show DartObject;
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_provider.dart';
import 'package:analyzer/dart/element/type_system.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;
import 'package:dartc_sources/types.dart';

part 'src/instances.dart';
part 'src/lanes.dart';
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
part 'src/shapes.dart';
part 'src/reified.dart';
part 'src/covariance.dart';
part 'src/classes.dart';
part 'src/object_classes.dart';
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
part 'src/open_calls.dart';
part 'src/function_apply.dart';
part 'src/messages.dart';
part 'src/deferred.dart';
part 'src/deferred_imports.dart';
part 'src/dispatch.dart';
part 'src/families.dart';
part 'src/features.dart';
part 'src/interfaces.dart';
part 'src/runtime_types.dart';
part 'src/type_objects.dart';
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
    // A standalone dartc has the libraries without documentation, which leaves
    // code on its lines.
    final fragment = element.firstFragment;
    final place = fragment.libraryFragment.lineInfo.getLocation(
      fragment.offset,
    );
    return Declaration(
      library: parent.library,
      name: '${parent.name}.closure@${place.lineNumber}:${place.columnNumber}',
    );
  }
  final member = switch (element) {
    ConstructorElement() when element.name != 'new' =>
      'new:${element.displayName}',
    GetterElement() => 'get:${element.displayName}',
    SetterElement() => 'set:${element.displayName}',
    _ => element.displayName,
  };
  return Declaration(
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
  required final StandardSources standard,
  final TopLevelFunctionElement? entry,
  final ForeignTypes? foreign,
  final Map<Declaration, int>? signatures,
  final Set<Declaration>? scalarFunctions,
  final bool checksAssertions = false,

  /// Whether what the program imports deferred is loaded while it runs.
  bool splits = false,
}) {
  final Features? features = splits ? Features(entry!.library) : null;

  /// The functions asked for whose code is missing or out of date.
  final _waiting = <_Instance>[];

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
      <
        Declaration,
        ({ForeignPrototype prototype, EntryIsolate isolate, bool forThreads})
      >{};

  /// Whether C enters the program by its exports.
  bool get isLibrary => entry == null;

  final _constants = _Constants();

  /// The variable of each deferred import, by its prefix.
  final _imports = <PrefixElement, Declaration>{};
  Map<String, ConstantData> get constants => _constants.data;
  final declarations = <Declaration, ExecutableElement>{};

  /// What [entry] reaches.
  Stream<MirFunction> command() {
    final main = _Routine(entry!, const []);
    if (_commandSignature(entry!)) {
      return _reachable({_request(main, _entryKinds(entry!)!)});
    }
    final takesAny = entry!.formalParameters.any((p) => p.isPositional);
    _deferred[start!] = _Deferred(
      start!,
      main,
      _Demand(const []),
      [if (takesAny) _Value.arguments],
      _Value.nullValue,
      (f, given) => f._callMain(given),
    );
    return _reachable({start!});
  }

  /// What the C entries of a library, [exports], reach.
  Stream<MirFunction> library(Set<ExecutableElement> exports) {
    final roots = <Declaration>{};
    for (final e in exports) {
      final kinds = _entryKinds(e);
      if (kinds == null) {
        refusals[declarationOf(e)] = _signatureFault(e);
      } else {
        final routine = _Routine(e, const []);
        if (_isForeignObject(e.returnType)) _lending.add(routine.declaration);
        roots.add(_request(routine, kinds));
      }
    }
    return _reachable(roots, exports);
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
  final _signatures = <CallSignature, CallSignature>{};

  /// The body that has each table.
  final _tables = <FunctionTable, Declaration>{};
  final _tableBodies = <Declaration, MirFunction>{};

  /// What the functions of each table take.
  final _shared = <Declaration, _Demand>{};

  /// The shapes of the records that can be general words, each with its tag.
  final _records = <String, ({_Record kind, int tag})>{};

  /// The answers of [_limitsOf].
  final _limits = <_Routine, List<_Kind?>>{};

  /// The answers of [_isCalled].
  final _called = <FormalParameterElement, bool>{};

  /// The function being built.
  _Unit? _building;

  /// The constant objects whose shape does not tell their type.
  final _constantInstances =
      <({String symbol, int size, _Reified owner, List<DartType> types})>[];

  /// What the deferred function being built has asked so far.
  List<_Answer>? _asked;

  /// What runs the work that a library schedules, if it does so at all.
  Declaration? eventLoop;

  /// The functions that [roots] reach. Deferred ones cover all classes once
  /// the others are built. Building one can request bodies that create more,
  /// which only happens finitely often, so building them again ends. Code that
  /// followed from less can have asked for functions that nothing calls now.
  Stream<MirFunction> _reachable(
    Set<Declaration> roots, [
    Set<ExecutableElement> exports = const {},
  ]) async* {
    while (true) {
      final reached = await _reach(roots, exports);
      if (_renew(reached)) continue;
      if (exports.isNotEmpty && eventLoop == null && _schedules) {
        eventLoop = _request(_objects.ownFunction(_eventLoop, const []), []);
        roots.add(eventLoop!);
        continue;
      }
      _finishConstants();
      _describeForms();
      _coverTypes();
      // Those have objects of their own.
      if (_renew(reached) || reached.any(_nowEntered)) continue;
      final bodies = Queue.of([
        for (final id in reached) ?_bodyAt(id) ?? _neverEntered(id),
      ]);
      if (!_objects.knowsAll(bodies)) {
        throw StateError('An object has a class without members.');
      }
      // Whoever gets them decides how long they last.
      _instances.clear();
      _deferred.clear();
      _tableBodies.clear();
      while (bodies.isNotEmpty) {
        yield bodies.removeFirst();
      }
      return;
    }
  }

  /// What [roots] reach. This builds all that has no code yet, and the deferred
  /// functions only when nothing else is left. The classes that the others make
  /// are known then, so their code is seldom out of date later.
  ///
  /// A member whose receiver can have none of the classes made so far has no
  /// caller that runs, so it is left until one is made. Classes only get more,
  /// so this ends too.
  Future<Set<Declaration>> _reach(
    Set<Declaration> roots,
    Set<ExecutableElement> exports,
  ) async {
    final reached = <Declaration>{}, next = Queue.of(roots);
    final deferred = <_Deferred>[], idle = <Declaration>{};
    while (true) {
      if (next.isEmpty) {
        final entered = idle.where(_nowEntered).toList();
        if (entered.isNotEmpty) {
          idle.removeAll(entered);
          next.addAll(entered);
          continue;
        }
        if (deferred.isEmpty) return reached;
        for (final call in deferred) {
          call.body = _complete(call);
          next.addAll(call.body?.callees ?? const []);
        }
        deferred.clear();
        next.addAll(_widenedAmong(reached));
        continue;
      }
      final id = next.removeFirst(), instance = _instances[id];
      final isNew = reached.add(id);
      if (instance != null && instance.waits) {
        if (!_isEntered(instance)) {
          idle.add(id);
          continue;
        }
        instance.waits = false;
        for (final library in instance.routine.sources) {
          await _declarations.read(library);
        }
        refusals.remove(id);
        final isExported = exports.contains(instance.routine.element);
        instance.body = _build(instance, isExported);
        next.addAll(_widenedAmong(reached));
      } else if (!isNew) {
        continue;
      }
      final body = _bodyAt(id);
      if (_deferred[id] case final call? when body == null && !call.isCurrent) {
        deferred.add(call);
      }
      next.addAll(body?.callees ?? const []);
    }
  }

  /// The functions among [reached] that calls have widened since, so
  /// that they are built again.
  List<Declaration> _widenedAmong(Set<Declaration> reached) {
    final widened = [
      for (final i in _waiting)
        if (reached.contains(i.id)) i.id,
    ];
    _waiting.clear();
    return widened;
  }

  MirFunction? _bodyAt(Declaration id) =>
      _instances[id]?.body ?? _deferred[id]?.body ?? _tableBodies[id];

  /// Where the building of each function that was left out stopped.
  final refusals = <Declaration, AstNode>{};

  /// Where the program first asked for each declaration that it uses.
  final uses = <Declaration, AstNode>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  /// The fields of each class that borrow an address, as [_borrowedLanes].
  final _borrowed = <int, int>{};
  final _unsendable = <InterfaceElement, bool>{};

  /// The first tag after those of the declared classes that is still free.
  late var _free = _objects.firstTag + _objects.elements.length;
  final _objectTags = _Tags(), _functionTags = _Tags();

  /// The first of [count] tags in a row that nothing else has.
  int _newTags(int count) => (_free += count) - count;
  int _tag([_Tags? family]) => (family ?? _objectTags)._take(_newTags);

  int _traced(InstanceEdges edges, {int borrowed = 0, _Tags? family}) {
    final id = _tag(family);
    layouts[id] = edges;
    _borrowed[id] = borrowed;
    return id;
  }

  /// The tags of general values once a body needs one. They lie before all
  /// others and that of null is the first, so one range has every object, with
  /// null or without.
  GeneralTags? get generalTags => _general;
  GeneralTags? _general;
  GeneralTags get _generalTags => _general ??= () {
    // The tag of a word that is no address is computed from these.
    const GeneralTags tags = (
      none: 0,
      integer: 1,
      boolean: 2,
      floating: 3,
      narrow: 4,
      wide: 5,
    );
    const plain = (strong: <int>[], weak: null);
    layouts[tags.integer] = plain;
    layouts[tags.floating] = plain;
    return tags;
  }();

  late final _byteList = _tag();
  late final _references = _tag();
  late final _words = _tag();

  late final _library = units.first.declaredFragment!.element;
  late final _system = _library.typeSystem;
  late final _provider = _library.typeProvider;

  late final _objects = _Objects(this);
  late final _closures = _Closures(this);
  late final _declarations = _Declarations(units, standard);
  late final _arguments = _Arguments(this);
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
  final _runtimeTypes = <String, ({_Word word, int hash, DartType type})>{};

  /// The forms of these types, in the order of their first use.
  final _forms = <({String symbol, _Sort sort, String key, DartType type})>[];
  final _formHashes = <String, int>{};

  /// Type parameters by their numbers.
  final _numbered = <TypeParameterElement>[];

  /// Whether some code compares types that only a run tells.
  bool _testsTypes = false;

  /// The library and static variables that bodies use, by getter.
  final variables = <Declaration, LibraryVariable>{};

  MirFunction? _build(_Instance instance, bool exported) {
    final _Instance(:id, :view, kinds: types) = instance;
    final routine = view, element = routine.element;
    final builder = _Builder(routine, this, instance);
    _building = instance;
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
    } finally {
      _building = null;
    }
    if (builder._prints) _printing.add(instance);
    return function;
  }

  /// Whether [routine] has parameters and a result this front end builds.
  bool _canBuild(_Routine routine, Declaration id) =>
      _supports(routine, resultUnused: id == start);

  /// The function that the process enters. Nothing uses its result, and what
  /// it scheduled runs before it returns.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20957-L20963)
  late final start = switch (entry) {
    null => null,
    final main when _commandSignature(main) => declarationOf(main),
    _ => Declaration(library: 'dartc:runtime', name: 'main'),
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

/// The class tags of one family. It gets as many at a time as it has, so few
/// ranges hold all of them however it takes turns with others.
final class _Tags() {
  var _next = 0, _left = 0, _count = 0;

  /// The next tag. [more] gives the first of so many others.
  int _take(int Function(int count) more) {
    if (_left == 0) _next = more(_left = _count == 0 ? 1 : _count);
    _left--;
    _count++;
    return _next++;
  }
}

final class const _OutsideSlice() implements Exception;

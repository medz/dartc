/// Translates the functions of a resolved program to MIR, each once for the
/// representations that reach it.
library;

import 'dart:collection';
import 'dart:io' show File, Platform, exit, stderr;
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/program.dart';
import 'package:dartc_ir/ssa.dart' hide FunctionBody;
import 'package:dartc_ir/tags.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'src/model/constant.dart';
import 'src/model/elements.dart';
import 'src/model/functions.dart';
import 'src/model/model.dart';
import 'src/model/shapes.dart';
import 'src/model/sharing.dart';
import 'src/model/source.dart';
import 'src/model/type_text.dart';
import 'src/model/types.dart';

export 'src/model/elements.dart';
export 'src/model/model.dart' show Model;
export 'src/model/sharing.dart' show readShared;
export 'src/model/types.dart';
export 'src/native_exports.dart';
export 'src/native_header.dart';
export 'src/native_signatures.dart' show lookupSignature;
export 'src/native_types.dart';

part 'src/combinations.dart';
part 'src/instances.dart';
part 'src/lanes.dart';
part 'src/libraries.dart';
part 'src/library_ends.dart';
part 'src/primitives.dart';
part 'src/memory.dart';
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
part 'src/tags.dart';
part 'src/numbering.dart';
part 'src/dump.dart';
part 'src/text.dart';
part 'src/places.dart';
part 'src/variables.dart';
part 'src/late.dart';
part 'src/extensions.dart';
part 'src/bindings.dart';
part 'src/routines.dart';
part 'src/reified.dart';
part 'src/covariance.dart';
part 'src/classes.dart';
part 'src/object_classes.dart';
part 'src/objects.dart';
part 'src/constructors.dart';
part 'src/walks.dart';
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
part 'src/handover.dart';
part 'src/heapless.dart';
part 'src/known_flags.dart';
part 'src/interfaces.dart';
part 'src/runtime_calls.dart';
part 'src/runtime_types.dart';
part 'src/type_objects.dart';
part 'src/constants.dart';
part 'src/catches.dart';
part 'src/traces.dart';
part 'src/covered_types.dart';
part 'src/type_tests.dart';
part 'src/records.dart';
part 'src/any_record.dart';
part 'src/boxes.dart';
part 'src/patterns.dart';
part 'src/streams.dart';
part 'src/suspensions.dart';
part 'src/switches.dart';
part 'src/cascades.dart';
part 'src/asserts.dart';
part 'src/outlines.dart';
part 'src/recalling.dart';
part 'src/stored_words.dart';

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) {
  if (element is LocalFunctionElement) {
    final owner = element.owner;
    final parent = declarationOf(
      owner is PropertyInducingElement
          ? owner.getter
          : owner as ExecutableElement,
    );
    return Declaration(
      library: parent.library,
      name: '${parent.name}.closure@${element.nth}',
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
        '${owner.name}.$member',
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
  final LibrarySources libraries, {

  /// What the program is compiled for.
  required final ({bool isDarwin, bool isMobile, bool isWindows, bool isArm64})
  machine,
  final TopLevelFunctionElement? entry,
  final ForeignTypes? foreign,
  final bool checksAssertions = false,
  final bool tracesErrors = false,
  final bool notesLines = false,

  /// Whether each thread of the host has an isolate of its own in a library.
  final bool hasManyHosts = false,

  /// Whether what the program imports deferred is loaded while it runs.
  bool splits = false,

  /// Whether external functions are those of the runtime itself. One without
  /// parameters gives the address of what has its name.
  final bool isRuntime = false,

  /// What the program had in common with this one before it changed.
  final Numbering? numbering,

  /// How errors name the place at an offset of a source.
  required final Position Function(SourceFile source, int offset) positionAt,
}) {
  this {
    _outline = !isRuntime && !_full;
    _clock.start();
  }

  final _DeferredParts? _features = splits
      ? _DeferredParts(entry!.library)
      : null;

  /// How each type is held, in the order of the types.
  final _kinds = <_Kind?>[];

  /// The functions asked for whose code is missing or out of date.
  final _waiting = <_Instance>[];

  /// The functions that are asked for.
  final _instances = <Declaration, _Instance>{};

  /// The types that each function and each class is asked for with.
  final _copies = <ExecutableElement, Set<_Routine>>{};
  final _classShapes = <InterfaceElement, List<List<DartType>>>{};

  /// What stands for the type parameters whose code all types share.
  final _reached = <TypeParameterElement, _Reached>{};

  /// The functions that print to standard output without asking the library,
  /// which holds until the program changes where `print` sends its lines.
  final _printing = <_Instance>{};
  bool _redirectsPrint = false;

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
        ({ForeignPrototype prototype, EntryIsolate isolate, Heapless? heapless})
      >{};

  /// Whether C enters the program by its exports.
  bool get isLibrary => entry == null;

  late final _Constants _constants = switch (numbering) {
    Numbering(:final _constants) => _constants..leave(),
    null => _Constants(),
  };

  /// The variable of each deferred import, by its prefix.
  final _imports = <_Prefix, Declaration>{};
  Map<String, ConstantData> get constants => _constants.data;
  final declarations = <Declaration, ExecutableElement>{};
  late final _lined = _Lined(hidesStarts: tracesErrors);

  /// What [entry] reaches.
  MirProgram command() {
    if (numbering case final numbering?) model.versions = numbering._versions;
    if (numbering case Numbering(_goesOn: true, _stored: final old?)) {
      try {
        final changes = _changesSince(old);
        final result = _partly(start!, old, changes);
        numbering!._nextStored = _Stored(
          LibraryMirStored._treesOf(libraries),
          {...old.world, ..._worldOf()},
          result.facts,
          old.idle,
          [
            ...old.classes,
            for (final c in _objects.created)
              (_TypeWriter(model)..add(c.shape)).words,
          ],
          {...old.recipes, ..._recipes()},
          _joinedQuestions(old),
          _generalOf(),
          _targetsStored(old.targets),
          _boxesStored(),
          _showsStored(),
          _madeStored(),
          _shapes,
          _reachedStored(old.reached),
        );
        return result;
      } on NeedsWhole catch (problem) {
        stderr.writeln('WHOLE ${problem.why}');
        numbering!
          ..reset()
          .._goesOn = false;
        rethrow;
      }
    }
    final main = _Routine(entry!, const []);
    if (_commandSignature(entry!)) {
      return _reachable({_request(main, _entryKinds(entry!)!)});
    }
    _deferred[start!] = _startOf(main);
    return _reachable({start!});
  }

  _Deferred _startOf(_Routine main) => _Deferred(
    start!,
    main,
    _Demand(const []),
    [if (entry!.formalParameters.any((p) => p.isPositional)) _Value.arguments],
    _Value.nullValue,
    (f, given) => f._callMain(given),
  );

  /// What the C entries of a library, [exports], reach.
  MirProgram library(Set<ExecutableElement> exports) {
    final roots = <Declaration>{};
    for (final e in exports) {
      final kinds = _entryKinds(e);
      if (kinds == null) {
        _refusals[declarationOf(e)] = _signatureFault(e);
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

  final _allKinds = <_Kind, _Kind>{};
  List<_Kind> _sameKinds(List<_Kind> kinds) => [
    for (final k in kinds) _allKinds[k] ??= k,
  ];

  final _generalScalars = <Scalar>{};

  /// What the last program had, as [_worldOf] says it, if this goes on from it.
  Set<String> _known = const {};
  _Recall? _recall;

  /// The [_shapes] of the last program.
  Map<int, int> _oldShapes = const {};
  final _deferred = <Declaration, _Deferred>{};
  final _signatures = <CallSignature, CallSignature>{};
  final _shortSignatures = <int, CallSignature>{};

  /// The body that has each table.
  final _tables = <TableOp<Object>, Declaration>{};
  final _tableBodies = <Declaration, BuiltFunction>{};

  /// What the bodies are packed with.
  late final PackedForms _packs =
      numbering?._packs ?? PackedForms(keepsLines: _hasLines);

  /// The answer of the last question for the names of all classes.
  _Names? _names;

  /// What the functions of each table take.
  final _shared = <Declaration, _Demand>{};

  /// The objects that hold records, by the kinds of their fields.
  final _boxes = <String, _RecordBox>{};

  /// What each [_SoleBox] asks.
  final _soleBoxes = <_SoleBox, (_RecordBox, _Record)>{};

  /// Which records each shared parameter takes, and the callers that pass them.
  late final _recordArguments =
      <FormalParameterElement, ({Set<_Record> kinds, Set<_Unit> users})>{};

  /// The answers of [_limitsOf].
  final _limits = <_Routine, List<_Kind?>>{};

  /// The answers of [_isCalled].
  final _called = <FormalParameterElement, bool>{};

  /// The function being built.
  _Unit? _building;

  /// Whether the types that code asks for of any value are shown.
  final _typesShown = <bool>{};

  /// Whether any query of a general value can ask for a record type.
  bool _asksRecords = false;

  /// The constant objects whose shape does not tell their type.
  final _constantInstances =
      <({String symbol, int size, _Reified owner, List<DartType> types})>[];

  /// What the deferred function being built has asked so far.
  List<_Answer>? _asked;

  /// What runs the work that a library schedules, if it does so at all.
  Declaration? eventLoop;

  /// What ends what an isolate of the host has open, in a library that has more
  /// than the one of its host.
  Declaration? libraryCleanup;

  /// The functions that [roots] reach. Deferred ones cover all classes once
  /// the others are built. Building one can request bodies that create more,
  /// which only happens finitely often, so building them again ends. Code that
  /// followed from less can have asked for functions that nothing calls now.
  MirProgram _reachable(
    Set<Declaration> roots, [
    Set<ExecutableElement> exports = const {},
  ]) {
    while (true) {
      final reached = <Declaration>{};
      _idle.clear();
      _classesSeen = 0;
      _reach(roots, reached, exports);
      if (_only != null) {
        stderr.writeln(
          'ONLY ${_clock.elapsedMicroseconds} us ${reached.length}',
        );
        if (_dumpPath == null) exit(0);
        _Dump(this).write();
      }
      if (_renew(reached, exports)) continue;
      if (exports.isNotEmpty && _entersMore(roots, exports)) continue;
      _finishConstants();
      _describeForms();
      if (reached.contains(_typeTextGeneral)) _showTypes();
      // Those have objects of their own.
      if (_renew(reached, exports) || _lacks(reached)) continue;
      final bodies = [
        for (final id in reached) ?_bodyAt(id) ?? _neverEntered(id),
      ];
      if (numbering == null && !_objects.knowsAll(_packs.operations)) {
        throw StateError('An object has a class without members.');
      }
      if (_dumpPath != null) _Dump(this).write();
      if (Platform.environment['DARTC_PARTS'] != null) {
        stderr.writeln(
          'PARTS late $_lateCount ${_lateTime ~/ 1000} ms, system '
          '$_systemCount ${_systemTime ~/ 1000} ms, rest $_bodyCount '
          '${_bodyTime ~/ 1000} ms, all ${_clock.elapsedMilliseconds} ms, '
          'left ${bodies.length}',
        );
      }
      final idle = {
        for (final i in _instances.values)
          if (i.waits) i.id,
      };
      final recipes = numbering == null ? null : _recipes();
      final world = numbering == null ? null : _worldOf();
      final questions = numbering == null ? null : _questions(reached);
      // Whoever gets them decides how long they last.
      _instances.clear();
      _copies.clear();
      _deferred.clear();
      _tableBodies.clear();
      _settleTags();
      if (numbering case final numbering?) {
        final known = numbering._settle(this, bodies);
        numbering.isWhole = true;
        final facts = _facts(known, exports);
        numbering._nextStored = _Stored(
          LibraryMirStored._treesOf(libraries),
          world!,
          facts,
          idle,
          [
            for (final c in _objects.created)
              (_TypeWriter(model)..add(c.shape)).words,
          ],
          recipes!,
          questions!,
          _generalOf(),
          _targetsStored(),
          _boxesStored(),
          _showsStored(),
          _madeStored(),
          _shapes,
          _reachedStored(),
        );
        _constants.leave();
        return MirProgram(facts, numbering._settled, known);
      }
      final facts = _facts(bodies, exports);
      _packs.replace(_settled);
      return MirProgram(facts, _packs.operations, bodies);
    }
  }

  /// Adds what [roots] reach to [reached]. This builds all that has no code
  /// yet, and the deferred functions only when nothing else is left. The
  /// classes that the others make are known then, so their code is seldom out
  /// of date later.
  ///
  /// A member whose receiver can have none of the classes made so far has no
  /// caller that runs, so it is left until one is made. Classes only get more,
  /// so this ends too.
  void _reach(
    Iterable<Declaration> roots,
    Set<Declaration> reached,
    Set<ExecutableElement> exports,
  ) {
    final next = Queue.of(roots), deferred = <_Deferred>[];
    if (_only != null) {
      next.clear();
      next.addAll(_allOf(_only!));
    }
    while (true) {
      if (next.isEmpty) {
        // Only a new class can be the receiver of more.
        if (_classesSeen != _objects.created.length) {
          _classesSeen = _objects.created.length;
          final entered = _idle.where(_nowEntered).toList();
          _idle.removeAll(entered);
          next.addAll(entered);
          continue;
        }
        if (_only != null) {
          next.addAll(_closuresOf(_only!));
          if (next.isEmpty) return;
          continue;
        }
        if (deferred.isEmpty) return;
        for (final call in deferred) {
          final at = _clock.elapsedMicroseconds;
          call.body = _packed(_complete(call));
          _lateTime += _clock.elapsedMicroseconds - at;
          _lateCount++;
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
          _idle.add(id);
          continue;
        }
        instance.waits = false;
        if (_only != null && id.library != _only) {
          _external.add(id);
          continue;
        }
        _refusals.remove(id);
        final isExported = exports.contains(instance.routine.element);
        final at = _clock.elapsedMicroseconds;
        instance.body = _packed(_build(instance, isExported));
        final took = _clock.elapsedMicroseconds - at;
        if (id.library.startsWith('dart:')) {
          _systemTime += took;
          _systemCount++;
        } else {
          _bodyTime += took;
          _bodyCount++;
        }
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

  /// The members that are reached without an object to call them on so far.
  final _idle = <Declaration>{};

  /// How many classes there were when [_idle] was last looked through.
  int _classesSeen = 0;

  BuiltFunction? _bodyAt(Declaration id) =>
      _instances[id]?.body ?? _deferred[id]?.body ?? _tableBodies[id];

  /// Only what calls what is asked until the program is whole, and the rest
  /// takes a tenth of its room like this.
  BuiltFunction? _packed(MirFunction? body) => body == null
      ? null
      : BuiltFunction(
          _packs.pack(body),
          body.blocks.fold(0, (n, b) => n + b.definitions.length),
          body.callees,
        );

  /// Where the building of each function that was left out stopped.
  final _refusals = <Declaration, Site>{};

  /// The functions whose parameters and results are all numbers or booleans.
  final _scalarFunctions = <Declaration>{};

  /// Where the program first asked for each declaration that it uses.
  final uses = <Declaration, Site>{};

  /// The reference fields of each constructed class, by class tag.
  final layouts = <int, InstanceEdges>{};

  /// The fields of each class that borrow an address, as [_borrowedLanes].
  final _borrowed = <int, int>{};
  final _unsendable = <InterfaceElement, bool>{};

  late final _Tags _tags = switch (numbering) {
    Numbering(:final _tags, :final _stored, :final _goesOn) =>
      _stored == null || !_goesOn ? (_tags..begin()) : (_tags..beginPart()),
    null => _Tags(_objects.endTag),
  };

  /// The tags of general values once a body needs one. They lie before all
  /// others and that of null is the first, so one range has every object, with
  /// null or without.
  GeneralTags? _general;

  late final _byteList = _tags.take('bytes');
  late final _references = _tags.take('references');
  late final _words = _tags.take('words');

  late final Model model = libraries.own.first.model;

  late final _objects = _Objects(this);
  late final _closures = _Closures(this);
  late final _arguments = _Arguments(this);
  late final _failures = _Failures(this);

  /// Whether some code can read the trace of a throw.
  late bool readsTraces = _hasLines;

  /// Whether C has functions for handles, which can also throw.
  bool servesHandles = false;

  /// Whether C can send objects to a port.
  bool receivesFromC = false;

  /// Whether each isolate has what others keep at one place for the process.
  late bool startsIsolates = hasManyHosts;

  /// Whether some code ends the isolate that runs it.
  bool endsIsolates = false;

  /// Whether each export has its [guardOf], which it has if [_endsLibrary].
  bool _isGuarded = false;

  /// Whether some code asks for the names of the program's functions, and the
  /// one that their addresses count from, if some code looks one up.
  bool _readsNames = false;
  Declaration? _namesBase;

  /// The object for each type that a program has as a value, by its key.
  final _runtimeTypes = <String, ({_Word word, int hash, DartType type})>{};

  /// The forms of these types, in the order of their first use.
  final _forms = <({String symbol, _Sort sort, String key, DartType type})>[];
  late final _formHashes = <String, int>{};

  /// Type parameters by their numbers.
  final _numbered = <TypeParameterElement>[];

  /// Whether some code compares types that only a run tells.
  bool _testsTypes = false;

  /// Whether some code makes types that the compiler does not know.
  bool _makesTypes = false;

  /// Whether a type object has the type of a generic function in it.
  bool _namesGenericFunctions = false;
  bool _namesFutureOr = false;

  /// The library and static variables that bodies use, by getter.
  final variables = <Declaration, LibraryVariable>{};

  MirFunction? _build(_Instance instance, bool exported) {
    final _Instance(:id, :view, kinds: types) = instance;
    final routine = view, element = routine.element;
    final builder = _Builder(routine, this, instance);
    _building = instance;
    MirFunction function;
    try {
      if (element case PropertyAccessorElement(:final variable?)
          when _nonlocal(variable) || variable.isLate) {
        return builder.accessor(id, types, variable);
      }
      if (element is ConstructorElement &&
          (!element.isFactory || element.redirectedConstructor != null)) {
        function = routine.isBody
            ? builder.constructorBody(id, types)
            : builder.constructor(id, types);
      } else {
        if (!exported && !_canBuild(routine, id)) {
          _refusals[id] = (source: element.source, node: element.body);
          return null;
        }
        function = switch ((element.isAsynchronous, element.isGenerator)) {
          _ when routine.isForwarder => builder.forwarder(id, types),
          (true, true) => builder.asynchronousGenerator(id, types),
          (true, false) => builder.asynchronous(id, types),
          (false, true) => builder.generator(id, types),
          (false, false) => builder.build(id, types),
        };
      }
    } on _Abrupt {
      function = builder._finish(id);
    } on _OutsideSlice {
      if (builder.site case final site?) _refusals[id] = site;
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
  /// [Scripts](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20959-L20965)
  late final start = switch (entry) {
    null => null,
    final main when _commandSignature(main) => declarationOf(main),
    _ => Declaration(library: 'dartc:runtime', name: 'main'),
  };
}

/// Compiles a program or library for a target. [ObjectPlan] selects what its
/// entries reach, and [writeNativeLibrary] and [CommandImage] give the files.
library;

import 'dart:async' show StreamIterator, unawaited;
import 'dart:collection' show Queue, UnmodifiableMapBase;
import 'dart:convert' show JsonEncoder, jsonEncode, utf8;
import 'dart:io' show File, Platform, ProcessInfo, stderr;
import 'dart:isolate' show Isolate, ReceivePort, SendPort;
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc/compiler.dart'
    show CompileFailure, LibraryKind, SourceProblem, Target;
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_digest/dartc_digest.dart' show hexOf, sha256;
import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/program.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_isa/allocation.dart' show integerFrameBound;
import 'package:dartc_isa/dartc_isa.dart' show Isa;
import 'package:dartc_linker/dartc_linker.dart'
    show
        ImageSections,
        LinkedImage,
        LinkedPlaces,
        bindText,
        keepsPlaces,
        lastImage;
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/dwarf.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/console.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_sources/dartc_sources.dart'
    show Program, StandardLibraries;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_windows/services.dart'
    show
        isolateKey,
        startWindows,
        windowsDirectory,
        windowsStackServices,
        windowsStart;

import 'src/other_collector.dart'
    if (dartc.library.collector) 'dartc:collector';
import 'src/output.dart';
import 'src/symbolize.dart';

export 'package:dartc_assets/dartc_assets.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
        LibraryFile,
        SystemUse,
        parseAssets;
export 'package:dartc_hooks/dartc_hooks.dart' show HookAssets, runBuildHooks;

export 'src/output.dart'
    show CommandImage, ProgramModules, writeLinkedNames, writeNativeLibrary;

export 'package:dartc_ir/program.dart' show Refusal;

export 'src/symbolize.dart' show Symbolizer;

part 'src/binding_flow.dart';
part 'src/asset_index.dart';
part 'src/asset_loader.dart';
part 'src/own_services.dart';
part 'src/system_uses.dart';
part 'src/bindings.dart';
part 'src/call_lines.dart';
part 'src/command.dart';
part 'src/debugging.dart';
part 'src/heap.dart';
part 'src/heapless.dart';
part 'src/interface.dart';
part 'src/made_first.dart';
part 'src/managed.dart';
part 'src/library_object.dart';
part 'src/library_entries.dart';
part 'src/export_order.dart';
part 'src/features.dart';
part 'src/parallel.dart';
part 'src/program.dart';
part 'src/thread_failures.dart';
part 'src/unwinding.dart';
part 'src/foreign.dart';
part 'src/foreign_code.dart';
part 'src/returns.dart';
part 'src/codegen.dart';
part 'src/interrupts.dart';
part 'src/isolates.dart';
part 'src/optimizing.dart';
part 'src/emission.dart';
part 'src/rebuilding.dart';
part 'src/linked_base.dart';
part 'src/kept_code.dart';
part 'src/traces.dart';
part 'src/runtime_code.dart';

/// The symbols of the declarations of the program that was selected last, from
/// which a tool tells what they are. Only code with assertions keeps them.
Map<Declaration, String>? lastSymbols;

/// Passes that copy a body into another stop at this size. What the program
/// itself writes has no limit.
const _maxInlined = 2048;

/// Code and the native imports it introduces.
typedef _CompiledCode = ({List<Fragment> fragments, Set<String> imports});

/// Selects what a command or the C entries of a library reach in a single set
/// of resolved libraries. [readCommand] or [readLibrary] comes first. This
/// keeps nothing of the libraries they get, so their analysis can end before
/// [command] or [library] goes on.
///
/// If [collectsAlways], the collector runs before every allocation.
final class ObjectPlan({
  required final Target target,
  bool simplifies = true,

  /// The most threads that share independent work, or null without a limit.
  int? threads,
  final bool checksAssertions = false,
  final bool collectsAlways = false,

  /// Whether each thread that calls a library has an isolate of its own.
  final bool isolatePerThread = false,

  /// Whether every program records traces, for the report of what ends it.
  final bool tracesErrors = false,

  /// The directory from which paths count in a file with the lines of calls, if
  /// a command gives one. Apart from that it only records traces.
  final String? linesRoot,

  /// Whether traces tell where calls are in the code, which the report of any
  /// failed check then has too.
  final bool tellsPlaces = false,

  /// Whether a command loads what it imports deferred from files.
  final bool splits = false,

  /// Whether the result may need the C library of Linux.
  bool usesCLibrary = true,
}) {
  final _functions = <Declaration, MirFunction>{};
  final _Codegen _code = _Codegen(target, threads, simplifies: simplifies)
    ..linesRoot = linesRoot
    ..usesCLibrary = usesCLibrary;
  late ProgramFacts _front;

  /// The functions of a command until [command] opens them.
  MirProgram? _read;

  LibraryMir _frontEnd(
    Program program,
    Model model,
    ForeignTypes foreign, [
    TopLevelFunctionElement? entry,
    bool isRuntime = false,
    Numbering? numbering,
  ]) => LibraryMir(
    sourcesOf(model.root),
    positionAt: program.positionAt,
    machine: (
      isDarwin: target.kernel == .darwin,
      isMobile: target.system.isMobile,
      isWindows: target.kernel == .windows,
      isArm64: target.architecture == .arm64,
    ),
    foreign: foreign,
    entry: entry,
    checksAssertions: checksAssertions,
    tracesErrors: tracesErrors,
    notesLines: linesRoot != null,
    hasManyHosts: isolatePerThread,
    splits: splits,
    isRuntime: isRuntime,
    numbering: numbering,
  );

  /// Opens the functions of [program].
  void _open(MirProgram program) {
    for (final function in program.functions) {
      final body = function.code.open(program.operations);
      _functions[body.declaration] = body;
      _code._signatures?[body.declaration] = body.parameters.length;
      _nameBody(body.declaration);
    }
    _functions.updateAll((_, candidate) {
      _code._verifyMir(candidate, .frontend, structured: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _code._verifyMir(body, .bindingPruning, structured: true);
      }
      return body;
    });
  }

  /// Whether neither [bodies] nor the runtime has the function [id].
  bool _isMissing(Declaration id, Map<Declaration, Object> bodies) =>
      !bodies.containsKey(id) &&
      id != throwObject &&
      id != uncaughtObject &&
      !libraryServices.containsKey(id) &&
      id.library != windowsLibrary &&
      id.library != _cLibrary &&
      !_code._assets.owns(id);

  /// What [bodies] reach from [roots]. Throws [Refusal] at the first
  /// declaration that has no body.
  Set<Declaration> _complete(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
  ) {
    final reached = _references((id) => bodies[id]?.callees, roots);
    for (final id in reached) {
      if (_isMissing(id, bodies)) throw _front.refusals[id]!;
    }
    return reached;
  }

  /// Gives the code of [id] a name that does not tell where its source is.
  void _nameBody(Declaration id) => _code.symbols.putIfAbsent(
    id,
    () => 'ssa.${_code.symbols.length}.${id.name}',
  );

  /// How C enters each function of a command that it calls.
  Map<Declaration, CEntry> _callbackEntries() => {
    for (final MapEntry(:key, :value) in _front.entries.entries)
      key: _unordered(
        value.prototype,
        _front.startsIsolates
            ? value.isolate
            : value.isolate == .ofThread
            ? .ofOnlyThread
            : .current,
      ),
  };

  /// Reads what the entry point of [program] reaches. The [numbering] is that of
  /// the same program before it changed.
  Future<void> readCommand(
    Program program, {
    AssetDemands? assets,
    Numbering? numbering,
  }) async {
    _code.libraries = program.standard;
    _code.source = program.paths.first;
    _code._foreignCode = _ForeignCode.of(assets, target);
    final foreign = _ForeignTypes(
      target,
      _code._assets,
      program,
      _code._foreignCode,
    );
    MirProgram translated() =>
        readShared(program.tables, found: numbering?.shared, (model) {
          final entry = model.entryPoint;
          if (entry == null) throw Refusal('no entry point');
          return _frontEnd(
            program,
            model,
            foreign,
            entry,
            false,
            numbering,
          ).command();
        });
    MirProgram read;
    try {
      read = translated();
    } on NeedsWhole {
      read = translated();
    }
    _read = read;
    _front = read.facts;
    if (_front.refusals[_front.start] case final refusal?) throw refusal;
  }

  /// Selects the reachable command or throws [Refusal] at its first unsupported declaration.
  EmitCommand command({
    required String identifier,
    required bool namesFunctions,
    AssetDemands? assets,
  }) {
    // All that read the program is dead here. If it stayed until a collection
    // happens to be due, the code would be made beside it.
    collectNext();
    _open(_read!);
    _read = null;
    final root = _front.start!;
    final selected = _select([root], start: root);
    if (_front.startsIsolates && selected.values.any(_interrupts)) {
      _pollInterrupts(selected, _code._heapless);
    }
    // The functions as the front end gave them are dead now too.
    collectNext();
    final reached = _complete(selected, [root]);
    _code._take(_front);
    _keepSymbols();
    return _code._command(
      root,
      selected,
      hasIsolates: _front.startsIsolates,
      // A listener only posts a message, which runs outside the foreign call.
      callsBack: _front.servesHandles || reached.contains(checkCallbackThread),
      entered: _callbackEntries(),
      demands: assets,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
      features: _front.features,
    );
  }

  /// Reads what the functions that the library [program] exports reach, and
  /// declares them for C.
  ///
  /// Throws [Refusal] at an export that is not supported yet.
  Future<String> readLibrary(Program program) async {
    _code.libraries = program.standard;
    _code.source = program.paths.first;
    final foreign = _ForeignTypes(target, _code._assets, program);
    final (:entries, :header, :read) = readShared(program.tables, (model) {
      final (:entries, :header) = _readCInterface(
        program,
        model,
        target,
        isolatePerThread: isolatePerThread,
      );
      final mir = _frontEnd(program, model, foreign);
      final read = mir.library({for (final e in entries) e.element});
      return (entries: entries, header: header, read: read);
    });
    _front = read.facts;
    _open(read);
    for (final export in entries) {
      final body = declarationOf(export.element);
      if (_front.refusals[body] case final refusal?) throw refusal;
      final guard = guardOf(body);
      final id = _settling(
        _functions.containsKey(guard) ? guard : body,
        Declaration(library: body.library, name: '${body.name}.entry'),
      );
      final abi = foreign.classify(export.signature);
      if (abi == null || _functions[id]!.signature.returnsLanes) {
        throw Refusal(
          'exporting this signature',
          _placeOf(program, export.element),
        );
      }
      _exports[id] = (name: export.name, abi: abi);
    }
    _settleCallbacks();
    return header;
  }

  /// The name and the C signature of each function of a library that C enters.
  final _exports = <Declaration, ({String name, ForeignPrototype abi})>{};

  void _keepSymbols() {
    assert(() {
      lastSymbols = _code.symbols;
      return true;
    }());
  }

  /// Builds a native object from all that the entries of a library reach, or
  /// throws [Refusal] at the first declaration it does not support.
  ///
  /// C passes native values and borrows no Dart objects across an
  /// export call. The collector stops at the C caller or resumes at the
  /// suspended Dart caller when C has entered the same library again.
  /// The export lock orders calls into the root isolate.
  /// [isShared] tells whether a loader will map the library alone.
  Future<NativeObject> library({required bool isShared}) async {
    final roots = [..._exports.keys, ?_front.libraryCleanup];
    final abis = _exports.map((id, export) => MapEntry(id, export.abi));
    final bodies = _select(roots);
    if (_front.startsIsolates && bodies.values.any(_interrupts)) {
      _pollInterrupts(bodies, _code._heapless);
    }
    final (:turns, :threads) = _callbacks(bodies);
    _complete(bodies, roots);
    _code._take(_front);
    _keepSymbols();
    final layout = _code._bindingLayout(bodies.values);
    final (:total, :pure) = _integerReturns(bodies.values);
    final allReturn = roots.followedBy(turns.keys).every(total.contains);
    final linux = _code.target.kernel == .linux;
    await _code._prepare(
      roots,
      bodies,
      returningEntries: linux && !allReturn ? roots.toSet() : const {},
    );
    _code._needsCLibrary(
      {for (final body in bodies.values) ...body.callees},
      null,
      isCommand: false,
    );
    final heap = _code._heapLayouts(bodies.values);
    if (heap.isNotEmpty) _code._nativeExits(bodies);
    // One without anything of its own needs none for each thread.
    final hasIsolates =
        _front.startsIsolates &&
        (heap.isNotEmpty || layout.length > 0 || _front.eventLoop != null);
    final thread = switch (_code.target.kernel) {
      .darwin => CallbackThread.darwin,
      .windows => CallbackThread.windows,
      .linux => CallbackThread.linuxHost,
    };
    final isolates = hasIsolates
        ? _code._isolateLayout(layout, thread, isLibrary: true)
        : null;
    final plan = _ExportPlan(
      bodies,
      abis,
      turns,
      heap: heap.isNotEmpty,
      bindings: layout.length > 0,
      allReturn: allReturn,
      host: hostOf(_code.target),
      inlineLocks: _code.target == .linuxX64,
      pure: pure,
      isolates: isolates,
      cleanup: _front.libraryCleanup,
      isPerThread: isolatePerThread,
      isShared: isShared,
    );
    final (code, _, _) = await _code._compile(
      roots,
      bodies,
      bindings: layout.offsets,
      usesHeap: heap.isNotEmpty,
      everyAllocation: collectsAlways,
      hostLinked: true,
      entered: {...plan.entered, ...threads},
      exports: plan,
      isolates: isolates,
      thread: thread,
    );
    return _code._libraryObject(
      code,
      _CEntries(
        _code.target,
        _exports.map((id, export) => MapEntry(id, export.name)),
        _code.symbols,
        abis,
        plan,
      ),
      bindings: layout,
      layouts: heap,
      collectsAlways: collectsAlways,
      runtime: await _code._libraryRuntime(plan, code, heap),
    );
  }
}

import 'dart:collection' show Queue;
import 'dart:convert' show jsonEncode, utf8;
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show AstNode, CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show
        Element,
        ExecutableElement,
        FieldElement,
        InterfaceElement,
        PropertyInducingElement,
        TopLevelFunctionElement;
import 'package:analyzer/dart/element/type.dart' show DartType, FunctionType;
import 'package:dartc/compiler_api.dart'
    show CompileFailure, LibraryKind, SourceProblem, Target;
import 'package:dartc_aarch64/assembler.dart'
    show
        arm64Bank,
        arm64CompareExchange,
        arm64EnterC,
        arm64ReturnFromC,
        arm64Throw,
        arm64Trampolines;
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_isa/allocation.dart' show integerFrameBound;
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_sources/dartc_sources.dart' show Program;
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

import 'src/console.dart';
import 'src/output.dart';

export 'package:dartc_aarch64/assembler.dart'
    show Arm64Assembler, Condition, Neon;
export 'package:dartc_isa/dartc_isa.dart' show Access, Assembler, CodeLabel;
export 'package:dartc_x86_64/dartc_x86_64.dart'
    show Alu, Memory, Shift, Sse, X64Assembler, X64Condition;
export 'package:dartc_assets/dartc_assets.dart'
    show AssetDemands, AssetFailure, CodeSupply, parseAssets;
export 'package:dartc_hooks/dartc_hooks.dart' show runBuildHooks;
export 'package:dartc_ffi/dartc_ffi.dart';
export 'package:dartc_frontend/dartc_frontend.dart' show LibraryResolver;
export 'package:dartc_ir/verify.dart' show SsaVerificationError;
export 'package:dartc_object/dartc_object.dart' show DataFragment, NativeObject;
export 'package:dartc_sources/dartc_sources.dart'
    show Program, Sources, StandardLibraries;

export 'src/output.dart'
    show
        CommandImage,
        linkNativeExecutable,
        recursiveMutexFor,
        writeLinkedNames,
        writeNativeLibrary;

export 'src/runtime_sources.dart' show readRuntimePatches;

part 'src/binding_flow.dart';
part 'src/asset_index.dart';
part 'src/asset_loader.dart';
part 'src/own_services.dart';
part 'src/linux_stack.dart';
part 'src/bindings.dart';
part 'src/command.dart';
part 'src/heap.dart';
part 'src/interface.dart';
part 'src/managed.dart';
part 'src/library_object.dart';
part 'src/export_order.dart';
part 'src/parallel.dart';
part 'src/program.dart';
part 'src/foreign.dart';
part 'src/returns.dart';
part 'src/codegen.dart';
part 'src/traces.dart';

/// Passes that copy a body into another stop at this size. What the program
/// itself writes has no limit.
const _maxInlined = 2048;

({String path, int line, int column}) _position(AstNode node) {
  final unit = node.root as CompilationUnit;
  final at = unit.lineInfo.getLocation(node.offset);
  return (
    path: unit.declaredFragment!.source.fullName,
    line: at.lineNumber,
    column: at.columnNumber,
  );
}

/// Code and the native imports it introduces.
typedef CompiledCode = ({List<Fragment> fragments, Set<String> imports});

/// Selects what a command or the C entries of a library reach in a single set
/// of resolved libraries. The output holds nothing from another compiler.
///
/// If [collectsAlways], the collector runs before every allocation.
final class ObjectPlan(
  Iterable<CompilationUnit> units, {
  required Target target,
  bool simplifies = true,
  ({int resident, int? maximum}) parallel = (resident: 0, maximum: 0),
  TopLevelFunctionElement? entry,
  StandardSources? standard,
  bool? verifiesSsa,
  bool checksAssertions = false,
  final bool collectsAlways = false,
}) {
  final _functions = <Declaration, MirFunction>{};

  /// Why each body that the front end built is still refused.
  final _excluded = <Declaration, String>{};
  late final _Codegen _code;
  late final LibraryMir _mir;
  late final _ForeignTypes _foreign;

  this {
    _code = _Codegen(
      target,
      parallel,
      simplifies: simplifies,
      verifiesSsa: verifiesSsa,
    );
    _foreign = _ForeignTypes(target, _code._assets);
    _mir = LibraryMir(
      units,
      machine: (
        isDarwin: target.kernel == .darwin,
        isMobile: target.system.isMobile,
        isWindows: target.kernel == .windows,
        isArm64: target.architecture == .arm64,
      ),
      standard: standard,
      foreign: _foreign,
      entry: entry,
      signatures: _code._signatures,
      scalarFunctions: _code._scalars,
      checksAssertions: checksAssertions,
    );
  }

  Future<void> _accept(Stream<MirFunction> functions) async {
    await for (final candidate in functions) {
      _code._verifyMir(candidate, .frontend, structured: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _code._verifyMir(body, .bindingPruning, structured: true);
      }
      final id = body.declaration;
      _functions[id] = body;
      _code.symbols.putIfAbsent(
        id,
        () => 'ssa.${_code.symbols.length}.${id.name}',
      );
    }
  }

  /// Bodies with a source declaration. A dispatcher of general words has
  /// none.
  Map<Declaration, String> _aliases(Iterable<Declaration> ids) => {
    for (final id in ids)
      if (_mir.declarations[id] case final e?)
        declarationOf(e): _code.symbols[id]!,
  };

  /// The bodies that [contract] wants to find in the code, and the one that a
  /// reader of its text can do without.
  Set<Declaration> _named(
    Iterable<Declaration> ids,
    SsaCodeContract? contract,
  ) => {
    integerString,
    if (contract case SsaCodeContract(:final requiredBodies))
      for (final id in ids)
        if (requiredBodies.contains(id) ||
            switch (_mir.declarations[id]) {
              final e? => requiredBodies.contains(declarationOf(e)),
              null => false,
            })
          id,
  };

  /// How C enters each of the [selected] bodies that it calls.
  Map<Declaration, CEntry> _callbackEntries(
    Map<Declaration, MirFunction> selected, {
    required bool hasIsolates,
  }) => {
    for (final MapEntry(:key, :value) in _mir.entries.entries)
      if (selected.containsKey(key))
        key: (
          prototype: value.prototype,
          mutex: null,
          wordLock: false,
          reentrantHeap: false,
          rewinds: false,
          isolate: hasIsolates
              ? value.isolate
              : value.isolate == .ofThread
              ? .ofOnlyThread
              : .current,
        ),
  };

  /// Selects the reachable command or throws [SsaRefusal] at its first unsupported declaration.
  Future<EmitCommand> command({
    required String identifier,
    required bool namesFunctions,
    AssetDemands? assets,
    SsaCodeContract? contract,
  }) async {
    final root = _mir.start;
    if (root == null) throw SsaRefusal('no entry point');
    await _accept(_mir.command());
    if (!_functions.containsKey(root)) {
      throw _unbuilt(root);
    }
    final selected = _select(
      [root],
      scope: _code.simplifies && !collectsAlways,
      assets: assets,
    );
    final reached = _references(selected, [root]);
    final missing = reached
        .where(
          (id) =>
              !selected.containsKey(id) &&
              id != throwObject &&
              !libraryServices.containsKey(id) &&
              id.library != windowsLibrary &&
              !_code._assets.owns(id),
        )
        .firstOrNull;
    if (missing != null) {
      throw _unbuilt(missing);
    }
    _functions.clear();
    _code.general = _mir.generalTags;
    _code.constants = .of(_mir.constants);
    _code.labels = _mir.labels;
    final hasIsolates = _mir.startsIsolates;
    _code._prepare(
      [root],
      selected,
      _mir.layouts,
      named: _named(selected.keys, contract),
    );
    final heap = _heapLayouts(selected.values, _mir.layouts, _mir.generalTags);
    // A listener only posts a message, which runs outside the foreign call.
    if (heap.isNotEmpty &&
        (_mir.servesHandles || reached.contains(checkCallbackThread))) {
      _nativeExits(selected);
    }
    final bindings = _bindingLayout(selected.values);
    final thread = _callbackThread(selected.values);
    return _code._command(
      root,
      selected,
      heap,
      isolates: hasIsolates
          ? IsolateLayout(
              bindings.length,
              hasTemplate: bindings.template != null,
              host: thread,
            )
          : null,
      thread: thread,
      entered: _callbackEntries(selected, hasIsolates: hasIsolates),
      bindings: bindings,
      demands: assets,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
      contract: contract,
      aliases: contract == null ? const {} : _aliases(selected.keys),
    );
  }

  CallbackThread _callbackThread(Iterable<MirFunction> bodies) =>
      _code.target.kernel == .darwin
      ? .darwin
      : _code.target.kernel == .windows
      ? .windows
      : bodies.any((f) => f.callees.contains(openLibrary))
      ? .linuxHost
      : .linuxKernel;

  /// Where and why [declaration] has no body: where building it stopped, or
  /// else its first use.
  SsaRefusal _unbuilt(Declaration declaration, [ExecutableElement? element]) {
    if (_excluded[declaration] case final reason?) {
      return _at(declaration, reason);
    }
    if (_mir.refusals[declaration] case final node?) {
      return SsaRefusal(
        '${unsupportedReason(node)}: ${_excerpt(node)}',
        _position(node),
      );
    }
    final target = element ?? _mir.declarations[declaration];
    final reason = target == null
        ? 'an operation on values of any type'
        : unsupportedUse(target);
    return switch (_mir.uses[declaration]) {
      final use? => SsaRefusal('$reason: ${_excerpt(use)}', _position(use)),
      null => _at(declaration, reason, element),
    };
  }

  String _excerpt(AstNode node) {
    final text = node.toSource().split('\n').first;
    return '`${text.length > 60 ? '${text.substring(0, 60)}…' : text}`';
  }

  /// Refuses [declaration] for [reason] at its name, or at that of the entry
  /// point if no source declares it.
  SsaRefusal _at(
    Declaration declaration,
    String reason, [
    ExecutableElement? element,
  ]) {
    final fragment = (element ?? _mir.declarations[declaration] ?? _mir.entry)!
        .firstFragment;
    final unit = fragment.libraryFragment;
    final at = unit.lineInfo.getLocation(
      fragment.nameOffset ?? fragment.offset,
    );
    return SsaRefusal(reason, (
      path: unit.source.fullName,
      line: at.lineNumber,
      column: at.columnNumber,
    ));
  }

  /// The name and the C signature of each function that C enters.
  (Map<Declaration, String>, Map<Declaration, ForeignPrototype>) _entered(
    List<CExport<Object?>> entries,
  ) {
    final exports = <Declaration, String>{};
    final abis = <Declaration, ForeignPrototype>{};
    for (final export in entries) {
      final body = declarationOf(export.element);
      if (!_functions.containsKey(body)) {
        throw _unbuilt(body, export.element);
      }
      final id = _settling(body);
      final abi = _foreign.classify(export.signature);
      if (abi == null || _functions[id]!.signature.returnsLanes) {
        throw _at(id, 'exporting this signature', export.element);
      }
      exports[id] = export.name;
      abis[id] = abi;
    }
    return (exports, abis);
  }

  /// What C enters for [body]. The work that it schedules runs before C
  /// continues, but not when code of the library calls it.
  Declaration _settling(Declaration body) {
    final loop = _mir.eventLoop;
    if (loop == null) return body;
    final id = (library: body.library, name: '${body.name}.entry');
    final signature = _functions[body]!.signature;
    final parameters = [
      for (var i = 0; i < _functions[body]!.parameters.length; i++) ValueId(i),
    ];
    final result = ValueId(parameters.length);
    _functions[id] = MirFunction(id, [
      BasicBlock(const BlockId(0), parameters, [
        (result, StaticCall(body, parameters, signature: signature)),
        (
          ValueId(result.index + 1),
          StaticCall(loop, const [], signature: _functions[loop]!.signature),
        ),
      ], Return(result)),
    ], signature: signature);
    _code.symbols[id] = _serviceSymbol(id);
    _code._signatures?[id] = parameters.length;
    return id;
  }

  void _checkLibrary(
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, String> exports,
  ) {
    final missing = _references(bodies, exports.keys)
        .where(
          (id) =>
              !bodies.containsKey(id) &&
              id != throwObject &&
              id != uncaughtObject &&
              !_code._assets.owns(id) &&
              !libraryServices.containsKey(id) &&
              id.library != windowsLibrary,
        )
        .firstOrNull;
    if (missing != null) {
      throw _unbuilt(missing);
    }
  }

  /// Builds a native object from all that its C [entries] reach, or throws
  /// [SsaRefusal] at the first declaration it does not support.
  ///
  /// C passes native values and borrows no Dart objects across an
  /// export call. The collector stops at the C caller or resumes at the
  /// suspended Dart caller when C has entered the same library again.
  /// The library owns one heap, and its export lock orders every entry.
  Future<NativeObject> library(
    List<CExport<Object?>> entries, {
    SsaObjectContract? contract,
  }) async {
    await _accept(_mir.library({for (final e in entries) e.element}));
    if (entries.isEmpty) throw SsaRefusal('a library without C entries');
    final (exports, abis) = _entered(entries);
    final roots = exports.keys;
    final bodies = _select(roots);
    _checkLibrary(bodies, exports);
    _functions.clear();
    _code.general = _mir.generalTags;
    _code.constants = .of(_mir.constants);
    _code.labels = _mir.labels;
    final layout = _bindingLayout(bodies.values);
    final (:total, :pure) = _integerReturns(bodies.values);
    final aliases = contract == null
        ? const <Declaration, String>{}
        : _aliases(bodies.keys);
    final allReturn = roots.every(total.contains);
    final linux = _code.target.kernel == .linux;
    _code._prepare(
      roots,
      bodies,
      _mir.layouts,
      named: _named(bodies.keys, contract),
      returningEntries: linux && !allReturn ? roots.toSet() : const {},
    );
    final heap = _heapLayouts(bodies.values, _mir.layouts, _mir.generalTags);
    if (heap.isNotEmpty) _nativeExits(bodies);
    final plan = _ExportPlan(
      bodies,
      abis,
      heap: heap.isNotEmpty,
      bindings: layout.length > 0,
      allReturn: allReturn,
      host: hostOf(_code.target),
      inlineLocks: _code.target == .linuxX64,
      pure: pure,
    );
    final (code, _, _) = await _code._compile(
      roots,
      bodies,
      bindings: layout.offsets,
      contract: contract,
      usesHeap: heap.isNotEmpty,
      everyAllocation: collectsAlways,
      hostLinked: true,
      entered: {
        ...plan.entered,
        // Those run on other threads, beside the exports.
        ..._callbackEntries(bodies, hasIsolates: false),
      },
      exports: plan,
    );
    contract?._checkBodies(_code.symbols, code.fragments, aliases);
    return _code._libraryObject(
      code,
      _CEntries(_code.target, exports, _code.symbols, abis, plan),
      bindings: layout,
      layouts: heap,
      collectsAlways: collectsAlways,
      contract: contract,
    );
  }
}

/// What a native code fixture requires this compiler to produce.
final class SsaCodeContract({
  required final Set<Declaration> requiredBodies,
  final void Function(int state, int layouts, int stackMaps)? onHeap,
}) {
  /// Exact input bytes to the linker, without section padding.
  void _recordHeap(Map<String, Uint8List> constants, int state) {
    onHeap?.call(
      state,
      constants[heapLayouts]?.length ?? 0,
      constants[heapSafepoints]?.length ?? 0,
    );
  }

  /// Refuses [fragments] that leave out a required body.
  void _checkBodies(
    Map<Declaration, String> symbols,
    Iterable<Fragment> fragments,
    Map<Declaration, String> aliases,
  ) {
    final emitted = {for (final fragment in fragments) fragment.symbol};
    for (final body in requiredBodies) {
      final symbol = symbols[body] ?? aliases[body];
      if (emitted.contains(symbol)) continue;
      throw StateError(
        'The new backend did not emit ${body.name} in ${body.library}.',
      );
    }
  }
}

/// What a fixture requires of an object or a library.
typedef SsaObjectContract = SsaCodeContract;

import 'dart:convert' show jsonEncode, utf8;
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show AstNode, CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show
        ExecutableElement,
        FieldElement,
        InterfaceElement,
        TopLevelFunctionElement;
import 'package:analyzer/dart/element/type.dart' show DartType, FunctionType;
import 'package:dartc/compiler_api.dart'
    show CompileFailure, SourceProblem, Target;
import 'package:dartc_aarch64/assembler.dart'
    show arm64Bank, arm64Throw, arm64Ticket;
import 'package:dartc_aarch64/dartc_aarch64.dart';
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
import 'package:dartc_macos/dartc_macos.dart' as macho show pageBytes;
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
        writeNativeLibrary;

export 'src/runtime_sources.dart' show readRuntimePatches;

part 'src/binding_flow.dart';
part 'src/asset_index.dart';
part 'src/asset_loader.dart';
part 'src/linux_functions.dart';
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

// Lowering can add a selection per block parameter, a conversion buffer or
// one binding base per block accessing a variable.
final _maxMirValues = maxValues ~/ 2;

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
  bool? verifiesSsa,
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
      foreign: _foreign,
      entry: entry,
      signatures: _code._signatures,
      scalarFunctions: _code._scalars,
    );
  }

  bool _fits(int count, CallSignature signature) =>
      switch (_code.target.architecture) {
        .arm64 => count <= maxParameters,
        .x64 => x64.fitsRegisters(count, signature),
      };

  Future<bool> _accept(
    Stream<MirFunction> functions, {
    Declaration? root,
    Set<Declaration> exports = const {},
  }) async {
    var needsCount = false;
    await for (final candidate in functions) {
      _code._verifyMir(candidate, .frontend, structured: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _code._verifyMir(body, .bindingPruning, structured: true);
      }
      if (!exports.contains(body.declaration) &&
          !_fits(body.parameters.length, body.signature)) {
        _excluded[body.declaration] = 'a function with this many parameters';
        continue;
      }
      if (body.valueLimit > _maxMirValues) {
        _excluded[body.declaration] = 'a function of this size';
        continue;
      }
      if (_mir.entry != null) {
        final use = listUse(body, _mir.listParameters);
        if (use == .other) {
          _excluded[body.declaration] = 'this use of a list of strings';
          continue;
        }
        if (body.declaration == root) needsCount = use == .length;
      }
      final id = body.declaration;
      _functions[id] = body;
      _code.symbols.putIfAbsent(
        id,
        () => 'ssa.${_code.symbols.length}.${id.name}',
      );
    }
    return needsCount;
  }

  /// Bodies with a source declaration. A dispatcher of general words has
  /// none.
  Map<Declaration, String> _aliases(Iterable<Declaration> ids) => {
    for (final id in ids)
      if (_mir.declarations[id] case final e?)
        declarationOf(e): _code.symbols[id]!,
  };

  /// The bodies that [contract] wants to find in the code.
  Set<Declaration> _named(
    Iterable<Declaration> ids,
    SsaCodeContract? contract,
  ) => {
    if (contract case SsaCodeContract(:final requiredBodies))
      for (final id in ids)
        if (requiredBodies.contains(id) ||
            switch (_mir.declarations[id]) {
              final e? => requiredBodies.contains(declarationOf(e)),
              null => false,
            })
          id,
  };

  /// Selects the reachable command or throws [SsaRefusal] at its first unsupported declaration.
  Future<EmitCommand> command({
    required String identifier,
    required bool namesFunctions,
    AssetDemands? assets,
    SsaCodeContract? contract,
  }) async {
    final entry = _mir.entry;
    if (entry == null) throw SsaRefusal('no entry point');
    final root = declarationOf(entry);
    final needsCount = await _accept(_mir.command(), root: root);
    if (!_functions.containsKey(root)) {
      throw _unbuilt(root);
    }
    if (_mir.callbackCount != 0 &&
        _functions.values.any((body) => body.callees.contains(root))) {
      throw _at(root, 'recursive registration of a native callback');
    }
    final selected = _select(
      [root],
      scope: _code.simplifies && !collectsAlways,
      assets: assets,
    );
    // A pruned branch may have sent a declaration to the frontend.
    // Only retained callers can put this command in the host namespace.
    if (_code.target.system == .linux) _code._bindProcess(selected);
    final reached = _references(selected, [root]);
    final missing = reached
        .where(
          (id) =>
              !selected.containsKey(id) &&
              !libraryServices.containsKey(id) &&
              !_code._assets.owns(id),
        )
        .firstOrNull;
    if (missing != null) {
      throw _unbuilt(missing);
    }
    _functions.clear();
    _code._prepare([root], selected, named: _named(selected.keys, contract));
    _code.general = _mir.generalTags;
    _code.constants = _mir.constants;
    final heap = _heapLayouts(selected.values, _mir.layouts, _mir.generalTags);
    // Only a synchronous callback can enter Dart while C holds this stack.
    // A listener only posts. Its owner drains outside the foreign call.
    if (heap.isNotEmpty && reached.contains(checkCallbackThread)) {
      _nativeExits(selected);
    }
    // The consumer owns the environment. A unique destination therefore
    // needs only the payloads in its queue, including for traced captures.
    final listener = _mir.singleListener;
    final single = listener != null && selected.containsKey(listener.sender);
    return _code._command(
      root,
      selected,
      heap,
      callbacks: (
        thread: _code.target.system != .linux
            ? .darwin
            : selected.values.any((f) => f.callees.contains(openLibrary))
            ? .linuxHost
            : .linuxKernel,
        count: _mir.callbackCount,
        words: _mir.callbackWords,
        single: single ? listener : null,
      ),
      bindings: _bindingLayout(selected.values),
      demands: assets,
      needsCount: needsCount,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
      contract: contract,
      aliases: contract == null ? const {} : _aliases(selected.keys),
    );
  }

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

  void _checkLibrary(
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, String> exports,
  ) {
    final missing = _references(
      bodies,
      exports.keys,
    ).where((id) => !bodies.containsKey(id)).firstOrNull;
    if (missing != null) {
      throw _unbuilt(missing);
    }
    for (final body in bodies.values) {
      for (final id in body.callees.where(exports.containsKey)) {
        final target = bodies[id]!;
        if (!_fits(target.parameters.length, target.signature)) {
          throw _at(id, 'calling an export with this many parameters');
        }
      }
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
    await _accept(
      _mir.library({for (final e in entries) e.element}),
      exports: {for (final e in entries) declarationOf(e.element)},
    );
    if (entries.isEmpty) throw SsaRefusal('a library without C entries');
    final exports = <Declaration, String>{};
    final abis = <Declaration, ForeignPrototype>{};
    for (final export in entries) {
      final id = declarationOf(export.element);
      if (!_functions.containsKey(id)) {
        throw _unbuilt(id, export.element);
      }
      final abi = _foreign.classify(export.signature);
      if (abi == null || _functions[id]!.signature.carriesRecords) {
        throw _at(id, 'exporting this signature', export.element);
      }
      exports[id] = export.name;
      abis[id] = abi;
    }
    final roots = exports.keys;
    final bodies = _select(roots);
    _checkLibrary(bodies, exports);
    _functions.clear();
    final layout = _bindingLayout(bodies.values);
    final (:total, :pure) = _integerReturns(bodies.values);
    final aliases = contract == null
        ? const <Declaration, String>{}
        : _aliases(bodies.keys);
    final allReturn = roots.every(total.contains);
    final linux = _code.target.system == .linux;
    _code._prepare(
      roots,
      bodies,
      named: _named(bodies.keys, contract),
      returningEntries: linux && !allReturn ? roots.toSet() : const {},
    );
    final heap = _heapLayouts(bodies.values, _mir.layouts);
    if (heap.isNotEmpty) _nativeExits(bodies);
    final plan = _ExportPlan(
      bodies,
      abis,
      heap: heap.isNotEmpty,
      bindings: layout.bytes.isNotEmpty,
      allReturn: allReturn,
      linux: linux,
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
      exports: plan,
    );
    contract?._checkBodies(_code.symbols, code.fragments, aliases);
    return _libraryObject(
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

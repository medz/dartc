import 'dart:math' show max;
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show
        ExecutableElement,
        FieldElement,
        InterfaceElement,
        TopLevelFunctionElement,
        TopLevelVariableElement;
import 'package:dartc/compiler_api.dart' show Target;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ffi/dartc_ffi.dart'
    show CExport, NativeSignature, NativeFloating, NativeInteger, NativeType;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_isa/dartc_isa.dart' show NativeCalls;
import 'package:dartc_isa/allocation.dart'
    show
        calleeFrameBound,
        callFrameBounds,
        integerFrameBound,
        ownerCallBound,
        wordServiceFrameBound;
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_macos/dartc_macos.dart' as macho show pageBytes;
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

import 'src/console.dart';
import 'src/output.dart';

export 'package:dartc_aarch64/assembler.dart'
    show Arm64Assembler, Condition, Neon;
export 'package:dartc_isa/dartc_isa.dart' show Access, Assembler, CodeLabel;
export 'package:dartc_x86_64/dartc_x86_64.dart'
    show Alu, Memory, Shift, Sse, X64Assembler, X64Condition;
export 'package:dartc_assets/dartc_assets.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
        assembleAssets,
        parseAssets,
        placements;
export 'package:dartc_hooks/dartc_hooks.dart' show runBuildHooks;
export 'package:dartc_ffi/dartc_ffi.dart';
export 'package:dartc_frontend/dartc_frontend.dart'
    show LibraryResolver, declarationOf;
export 'package:dartc_ir/ssa.dart' show Declaration;
export 'package:dartc_ir/verify.dart' show SsaVerificationError;
export 'package:dartc_object/dartc_object.dart' show DataFragment, NativeObject;

export 'src/output.dart'
    show
        CommandImage,
        linkNativeExecutable,
        recursiveMutexFor,
        writeNativeLibrary;

export 'src/runtime_sources.dart' show readRuntimePatches;

part 'src/binding_flow.dart';
part 'src/bridge.dart';
part 'src/linux_stack.dart';
part 'src/bindings.dart';
part 'src/command.dart';
part 'src/heap.dart';
part 'src/managed.dart';
part 'src/initializer_summary.dart';
part 'src/library_object.dart';
part 'src/parallel.dart';
part 'src/program.dart';
part 'src/returns.dart';
part 'src/stack.dart';
part 'src/codegen.dart';

// Lowering can add a selection per block parameter, a conversion buffer or
// one binding base per block accessing a variable.
final _maxMirValues = maxValues ~/ 2;

/// Code and the native imports it introduces.
typedef CompiledCode = ({List<Fragment> fragments, Set<String> imports});

/// Selects closed commands, C exports and separately callable Dart functions
/// from a single set of resolved libraries.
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
  late final _Codegen _code;
  late final LibraryMir _mir;

  this {
    _code = _Codegen(
      target,
      parallel,
      simplifies: simplifies,
      verifiesSsa: verifiesSsa,
    );
    _mir = LibraryMir(
      units,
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
    Stream<MirFunction> functions, [
    Declaration? root,
  ]) async {
    var needsCount = false;
    await for (final candidate in functions) {
      _code._verifyMir(candidate, .frontend, structured: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _code._verifyMir(body, .bindingPruning, structured: true);
      }
      if (!_fits(body.parameters.length, body.signature) ||
          body.valueLimit > _maxMirValues) {
        continue;
      }
      if (_mir.entry != null) {
        final use = listUse(body, _mir.listParameters);
        if (use == .other) continue;
        if (body.declaration == root) needsCount = use == .length;
      }
      final id = body.declaration;
      _functions[id] = body;
      _code.symbols[id] = 'ssa.${_code.symbols.length}.${id.name}';
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is EnumLiteral) _code._enums[op.symbol] = op;
          if (op is StringLiteral) {
            _code._literals.putIfAbsent(
              op.text,
              () => 'dartc.string.${_code._literals.length}',
            );
          }
        }
      }
    }
    return needsCount;
  }

  Map<Declaration, String> _aliases(Iterable<Declaration> ids) => {
    for (final id in ids)
      declarationOf(_mir.declarations[id]!): _code.symbols[id]!,
  };

  /// Selects the reachable command or throws [SsaRefusal] at its first unsupported declaration.
  Future<EmitCommand> command({
    required String identifier,
    required bool namesFunctions,
    SsaCodeContract? contract,
  }) async {
    final entry = _mir.entry;
    if (entry == null) throw SsaRefusal('no entry point');
    final root = declarationOf(entry);
    final needsCount = await _accept(_mir.command(), root);
    if (!_functions.containsKey(root)) {
      throw _reason(
        'the entry point falls outside the SSA executable subset',
        root,
      );
    }
    final selected = _select([
      root,
    ], scope: _code.simplifies && !collectsAlways);
    final reached = _references(selected, [root]);
    final missing = reached
        .where(
          (id) => !selected.containsKey(id) && !libraryServices.containsKey(id),
        )
        .firstOrNull;
    if (missing != null) {
      throw _reason('SSA cannot emit ${missing.name}', missing);
    }
    _functions.clear();
    _code._prepare([root], selected);
    return _code._command(
      root,
      selected,
      _heapLayouts(selected.values, _mir.layouts),
      bindings: _bindingLayout(selected.values),
      needsCount: needsCount,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
      contract: contract,
      aliases: contract == null ? const {} : _aliases(selected.keys),
    );
  }

  /// Where and why [declaration] was left out, or [reason] at its name.
  SsaRefusal _reason(String reason, Declaration declaration) {
    if (_mir.refusals[declaration] case final node?) {
      final unit = node.root as CompilationUnit;
      final at = unit.lineInfo.getLocation(node.offset);
      final text = node.toSource().split('\n').first;
      return SsaRefusal(
        '`${text.length > 60 ? '${text.substring(0, 60)}…' : text}`',
        (
          path: unit.declaredFragment!.source.fullName,
          line: at.lineNumber,
          column: at.columnNumber,
        ),
      );
    }
    final fragment =
        (_mir.declarations[declaration] ?? _mir.entry)?.firstFragment;
    if (fragment == null) {
      return SsaRefusal('$reason in ${declaration.library}');
    }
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

  /// Builds a native object only when this compiler owns all of its C entries.
  ///
  /// C receives and passes only scalars, so no Dart object outlives an
  /// export call. The collector walks Dart frames up to the first return
  /// address outside this object's frame table, which is the C caller.
  /// The heap is one per process and the export lock orders every entry.
  Future<NativeObject?> library(
    List<CExport<Object?>> entries, {
    SsaObjectContract? contract,
  }) async {
    await _accept(_mir.library());
    final exports = <Declaration, String>{};
    final abis = <Declaration, NativeSignature>{};
    for (final export in entries) {
      final id = declarationOf(export.element);
      if (!_functions.containsKey(id) ||
          !_ScalarEntries.supports(export.signature)) {
        return null;
      }
      exports[id] = export.name;
      abis[id] = export.signature;
    }
    if (exports.isEmpty || exports.length != entries.length) return null;
    final roots = exports.keys;
    final bodies = _select(roots);
    if (!_references(bodies, roots).every(bodies.containsKey)) return null;
    _functions.clear();
    final layout = _bindingLayout(bodies.values);
    final (:total, :pure, boundedStack: _) = _integerReturns(bodies.values);
    final aliases = contract == null
        ? const <Declaration, String>{}
        : _aliases(bodies.keys);
    _code._prepare(roots, bodies);
    final heap = _heapLayouts(bodies.values, _mir.layouts);
    // Allocation reads and writes the shared heap state, so an entry
    // that can reach it is never ordered without the export lock.
    final shared = heap.isEmpty
        ? const <Declaration>{}
        : _collecting(bodies, const []);
    final (code, _, _) = await _code._compile(
      roots,
      bodies,
      bindings: layout.offsets,
      contract: contract,
      usesHeap: heap.isNotEmpty,
      everyAllocation: collectsAlways,
      hostLinked: true,
    );
    contract?._checkBodies(_code.symbols, code.fragments, aliases);
    return _libraryObject(
      code,
      _ScalarEntries(
        _code.target,
        exports,
        _code.symbols,
        abis,
        pure.difference(shared),
      ),
      bindings: layout,
      allReturn: roots.every(total.contains),
      heap: heap.isEmpty
          ? null
          : ManagedHeap(
              heap,
              everyAllocation: collectsAlways,
              frames: _frameUses(code.fragments),
            ),
      contract: contract,
    );
  }
}

/// What a native code fixture requires this compiler to produce.
final class SsaCodeContract({
  required final Set<Declaration> requiredBodies,
  final bool allowsLegacy = false,
  final Set<(Declaration, Declaration)> callsToLegacy = const {},
  final Set<Declaration> calledFromLegacy = const {},
  final Set<(Declaration, Declaration)> inlinedFromLegacy = const {},
  final Map<Declaration, bool> guardedReservations = const {},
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

  /// Refuses machine code from the existing compiler unless it is allowed.
  void beforeLegacyCode() {
    if (!allowsLegacy) {
      throw StateError('This object must not generate legacy machine code.');
    }
  }

  /// Refuses [fragments] that leave out a required body.
  void _checkBodies(
    Map<Declaration, String> symbols,
    Iterable<Fragment> fragments,
    Map<Declaration, String> aliases, {
    Map<Declaration, String> imported = const {},
    TextSection? callers,
  }) {
    final emitted = {
      for (final fragment in fragments) fragment.symbol: fragment,
    };
    for (final (caller, callee) in callsToLegacy) {
      final fragment = emitted[symbols[caller] ?? aliases[caller]];
      final name = imported[callee];
      if (fragment != null &&
          fragment.relocations.any((r) => r.kind.isCall && r.symbol == name)) {
        continue;
      }
      throw StateError(
        'Missing SSA call from ${caller.name} to the existing compiler’s ${callee.name}.',
      );
    }
    for (final (from, to) in inlinedFromLegacy) {
      final site =
          callers?.inlined[(imported[from], symbols[to] ?? aliases[to])];
      if (site == null || !_matches(callers!.bytes, site.pc, site.bytes)) {
        throw StateError('Missing inline body of ${to.name} in ${from.name}.');
      }
    }
    for (final MapEntry(key: from, value: guarded)
        in guardedReservations.entries) {
      final service = HeapEntry.reserve.symbol;
      final site = callers?.inlined[(imported[from], service)];
      if (site == null && !guarded) continue;
      if (site != null &&
          guarded &&
          _matches(callers!.bytes, site.pc, site.bytes) &&
          callers.relocations.any(
            (r) =>
                r.symbol == service &&
                r.kind.isCall &&
                r.offset ==
                    site.pc + site.bytes.length + (r.kind == .call32 ? 1 : 0),
          )) {
        continue;
      }
      throw StateError('Unexpected allocation site in ${from.name}.');
    }
    for (final body in calledFromLegacy) {
      final symbol = symbols[body] ?? aliases[body];
      if (!emitted.containsKey(symbol) ||
          callers == null ||
          !callers.relocations.any(
            (r) => r.kind.isCall && r.symbol == symbol,
          )) {
        throw StateError(
          'Missing call from the existing compiler to SSA ${body.name}.',
        );
      }
    }
    for (final body in requiredBodies) {
      final symbol = symbols[body] ?? aliases[body];
      if (emitted.containsKey(symbol)) continue;
      throw StateError(
        'The new backend did not emit ${body.name} in ${body.library}.',
      );
    }
  }
}

/// Ownership requirements for an object or static library.
typedef SsaObjectContract = SsaCodeContract;

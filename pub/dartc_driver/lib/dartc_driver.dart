import 'dart:math' show max;
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show FieldElement, InterfaceElement, TopLevelFunctionElement;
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
import 'package:dartc_isa/allocation.dart'
    show
        calleeFrameBound,
        callFrameBounds,
        integerFrameBound,
        ownerCallBound,
        wordServiceFrameBound;
import 'package:dartc_lowering/dartc_lowering.dart';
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

export 'src/console.dart' show writeDecimalLine;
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
final class ObjectPlan(
  Iterable<CompilationUnit> units, {
  required final Target target,
  final bool simplifies = true,
  final ({int resident, int? maximum}) parallel = (resident: 0, maximum: 0),
  final TopLevelFunctionElement? entry,
  final Never Function(BindingInitializer, String)? refuseInitializer,
  bool? verifiesSsa,
}) {
  final _functions = <Declaration, MirFunction>{};
  late final _Codegen _code;
  late final LibraryMir _mir;

  ({Declaration root, bool needsCount})? _command;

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

  Future<void> _accept(Stream<MirFunction> functions) async {
    final root = entry == null ? null : declarationOf(entry!);
    await for (final candidate in functions) {
      _code._verifyMir(candidate, .frontend, structured: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _code._verifyMir(body, .bindingPruning, structured: true);
      }
      final count = body.parameters.length;
      final fits = switch (target.architecture) {
        .arm64 => count <= maxParameters,
        .x64 => x64.fitsRegisters(count, body.signature),
      };
      if (!fits || body.valueLimit > _maxMirValues) {
        continue;
      }
      if (entry != null) {
        final use = listUse(body, _mir.listParameters);
        if (use == .other) continue;
        if (body.declaration == root) {
          _command = (root: root!, needsCount: use == .length);
        }
      }
      final id = body.declaration;
      _functions[id] = body;
      _code.symbols[id] = 'ssa.${_code.symbols.length}.${id.name}';
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is StringLiteral) {
            _code._literals.putIfAbsent(
              op.text,
              () => 'dartc.string.${_code._literals.length}',
            );
          }
        }
      }
    }
  }

  Map<Declaration, String> _aliases(Iterable<Declaration> ids) => {
    for (final id in ids)
      declarationOf(_mir.declarations[id]!): _code.symbols[id]!,
  };

  /// An executable whose reachable bodies can all be compiled here, or why it
  /// needs the existing compiler.
  Future<SsaCommandResult> command({
    required String identifier,
    required bool namesFunctions,
    bool collectsAlways = false,
    SsaCodeContract? contract,
  }) async {
    if (entry != null) await _accept(_mir.command());
    final command = _command;
    if (command == null) {
      final element = entry;
      return _fallback(
        'the entry point falls outside the SSA executable subset',
        element == null ? null : declarationOf(element),
      );
    }
    final (:root, :needsCount) = command;
    final selected = _select([root], scope: simplifies && !collectsAlways);
    final reached = _references(selected, [root]);
    final missing = reached
        .where(
          (id) => !selected.containsKey(id) && !libraryServices.containsKey(id),
        )
        .firstOrNull;
    if (missing != null) {
      return _fallback('SSA cannot emit ${missing.name}', missing);
    }
    _functions.clear();
    final prepared = _code._prepare([root], selected);
    return _code._command(
      root,
      prepared,
      _heapLayouts(prepared.values, _mir.layouts),
      needsCount: needsCount,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: collectsAlways,
      contract: contract,
      aliases: contract == null ? const {} : _aliases(prepared.keys),
    );
  }

  /// Where and why [declaration] was left out, or [reason] at its name.
  SsaCommandFallback _fallback(String reason, Declaration? declaration) {
    if (declaration == null) return SsaCommandFallback(reason);
    if (_mir.refusals[declaration] case final node?) {
      final unit = node.root as CompilationUnit;
      final at = unit.lineInfo.getLocation(node.offset);
      final text = node.toSource().split('\n').first;
      return SsaCommandFallback(
        '`${text.length > 60 ? '${text.substring(0, 60)}…' : text}`',
        (
          path: unit.declaredFragment!.source.fullName,
          line: at.lineNumber,
          column: at.columnNumber,
        ),
      );
    }
    final fragment = (_mir.declarations[declaration] ?? entry)?.firstFragment;
    if (fragment == null) {
      return SsaCommandFallback('$reason in ${declaration.library}');
    }
    final unit = fragment.libraryFragment;
    final at = unit.lineInfo.getLocation(
      fragment.nameOffset ?? fragment.offset,
    );
    return SsaCommandFallback(reason, (
      path: unit.source.fullName,
      line: at.lineNumber,
      column: at.columnNumber,
    ));
  }

  /// Builds a native object only when this compiler owns all of its C entries.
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
    if (!_closed(bodies, roots) || bodies.values.any(_allocates)) return null;
    _functions.clear();
    final layout = _bindingLayout(bodies.values);
    final (:total, :pure, boundedStack: _) = _integerReturns(bodies.values);
    final aliases = contract == null
        ? const <Declaration, String>{}
        : _aliases(bodies.keys);
    final prepared = _code._prepare(roots, bodies);
    final ((:fragments, :imports), _, _) = await _code._compile(
      roots,
      prepared,
      bindings: layout,
      contract: contract,
    );
    contract?._checkBodies(_code.symbols, fragments, aliases);
    return _libraryObject(
      fragments,
      _ScalarEntries(target, exports, _code.symbols, abis, pure),
      bindingBytes: 8 * layout.length,
      imports: imports,
      allReturn: roots.every(total.contains),
    );
  }
}

bool _closed(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) => _references(bodies, roots).every(bodies.containsKey);

/// What a native code fixture requires this compiler to produce.
final class SsaCodeContract({
  required final Set<Declaration> requiredBodies,
  final bool allowsLegacy = false,
  final Set<(Declaration, Declaration)> callsToLegacy = const {},
  final Set<Declaration> calledFromLegacy = const {},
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
    Iterable<Relocation> callers = const [],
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
    for (final body in calledFromLegacy) {
      final symbol = symbols[body] ?? aliases[body];
      if (!emitted.containsKey(symbol) ||
          !callers.any((r) => r.kind.isCall && r.symbol == symbol)) {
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

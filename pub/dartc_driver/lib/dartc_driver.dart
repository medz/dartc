import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show AstNode, CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show
        ExecutableElement,
        InterfaceElement,
        LibraryElement,
        TopLevelFunctionElement;
import 'package:analyzer/dart/element/type.dart' show DartType;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ffi/dartc_ffi.dart' show CExport, NativeSignature;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_object/macho_archive.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

export 'package:dartc_aarch64/dartc_aarch64.dart'
    show arm64Stubs, arm64StubBytes;
export 'package:dartc_object/bytes.dart' show ByteWriter;
export 'package:dartc_macos/dartc_macos.dart' show macosRecursiveMutex;
export 'package:dartc_object/macho_archive.dart';
export 'package:dartc_macos/format.dart';
export 'package:dartc_ffi/dartc_ffi.dart';
export 'package:dartc_frontend/dartc_frontend.dart' show declarationOf;
export 'package:dartc_ir/ssa.dart' show Declaration;
export 'package:dartc_ir/verify.dart' show SsaVerificationError;
export 'package:dartc_linker/dartc_linker.dart' show linkArm64Text;
export 'package:dartc_object/dartc_object.dart'
    show CallSite, Fragment, TextSection;

part 'src/binding_flow.dart';
part 'src/bindings.dart';
part 'src/heap.dart';
part 'src/initializer_summary.dart';
part 'src/returns.dart';

// Lowering can add a selection per block parameter, a conversion buffer or
// one binding base per block accessing a variable.
final _maxMirValues = maxValues ~/ 2;

// Minimum original MIR values per automatic worker, measured in #291.
const _valuesPerWorker = 128;

/// The native bodies and the storage and entries selected for this compilation.
typedef CompiledFunctions = ({
  List<Fragment> fragments,
  int bindingBytes,
  Map<Declaration, String> exports,
  Set<Declaration> total,
  Set<Declaration> pure,
});

/// The result of trying to build an executable entirely with SSA.
sealed class SsaCommandResult();

final class SsaCommandImage(final Uint8List bytes) extends SsaCommandResult;

final class SsaCommandFallback(
  final String reason, [
  final ({String path, int line, int column})? position,
]) extends SsaCommandResult;

/// The closed groups of native functions the front-end isolate can build from
/// the resolved libraries. Mixed callers can enter through the integer ABI.
final class ObjectPlan(
  final Iterable<CompilationUnit> units, {
  final TopLevelFunctionElement? entry,
  required List<CExport<Object?>> cExports,
  Iterable<CompilationUnit> Function(LibraryElement)? sdkUnits,
  final Never Function(BindingInitializer, String)? refuseInitializer,
  bool? verifiesSsa,
}) {
  final _functions = <Declaration, MirFunction>{};
  late final Map<Declaration, BindingInitializer> _initializers;
  late final Set<Declaration> _bridgeAbi;
  late final Map<InterfaceElement, int> _classTags;
  late final Set<Declaration> _guards;
  late final Set<Declaration> _typedGuards;
  late final Map<Declaration, int>? _signatures;
  late final Map<Declaration, ExecutableElement> _declarations;
  late final Map<int, List<int>> _layouts;
  late final Map<Declaration, AstNode> _refusals;

  final _abis = <Declaration, NativeSignature>{};
  late final bool _ownsCEntries;
  final _literals = <String, String>{};
  final _tagReaders = <Declaration>{};
  ({Declaration root, bool needsCount})? _command;

  /// The native symbol of each candidate, before choosing the artifact roots.
  final symbols = <Declaration, String>{};

  /// The C name of each exported function.
  final exports = <Declaration, String>{};

  late final _bridge = _statelessBodies();

  /// Entries that do not share any state with a separately owned artifact, by
  /// the declaration that the artifact calls.
  late final Map<Declaration, String> bridgeSymbols = .unmodifiable({
    for (final id in _bridgeEntries)
      declarationOf(_declarations[id]!): symbols[id]!,
  });

  late final _bridgeEntries = _bridge.keys.where(_bridgeAbi.contains);

  /// The tag of each class whose objects bridge entries take or return. The
  /// separately owned caller gives its objects of these classes these tags,
  /// and lays out their fields as this compiler does.
  late final Map<InterfaceElement, int> classTags =
      _bridgeEntries.any(_passesObjects) ? .unmodifiable(_classTags) : const {};

  bool _passesObjects(Declaration id) {
    final element = _declarations[id]!;
    bool isInt(DartType type) =>
        type.isDartCoreInt && type.nullabilitySuffix == .none;
    return !isInt(element.returnType) ||
        !element.formalParameters.every((p) => isInt(p.type));
  }

  this {
    // Every compilation with asserts on checks its SSA, as tests do.
    var asserts = false;
    assert(asserts = true);
    final verifies = verifiesSsa ?? asserts;
    _signatures = verifies
        ? {
            consoleLine: 1,
            getConsoleHook: 0,
            setConsoleHook: 1,
            decimalText: 2,
            allocateObject: 2,
            rememberStore: 2,
          }
        : null;
    final mir = buildLibraryMir(
      units,
      entry: entry,
      sdkUnits: sdkUnits,
      services: entry == null ? const {} : libraryServices,
      signatures: _signatures,
    );
    _declarations = mir.declarations;
    _refusals = mir.refusals;
    _layouts = mir.layouts;
    var needsCount = false;
    for (final candidate in mir.functions) {
      _verifyMir(candidate, .frontend, forwardOnly: true);
      final body = _pruneIntegerBranches(candidate);
      if (!identical(body, candidate)) {
        _verifyMir(body, .bindingPruning, forwardOnly: true);
      }
      if (body.parameters.length > maxParameters ||
          body.valueLimit > _maxMirValues) {
        continue;
      }
      if (entry != null) {
        final use = listUse(body, mir.listParameters);
        if (use == .other) continue;
        if (body.declaration == mir.command) needsCount = use == .length;
      }
      _functions[body.declaration] = body;
    }
    _initializers = mir.initializers;
    _bridgeAbi = mir.bridgeAbi;
    _classTags = mir.classTags;
    _guards = mir.guarded;
    _typedGuards = mir.typedGuards;
    if (mir.command case final root?) {
      _command = (root: root, needsCount: needsCount);
    }
    _nameFunctions();
    for (final export in cExports) {
      final id = declarationOf(export.element);
      if (!symbols.containsKey(id)) continue;
      final abi = export.signature;
      if (!ScalarEntries.supports(abi)) continue;
      exports[id] = export.name;
      _abis[id] = abi;
    }
    _ownsCEntries = exports.isNotEmpty && exports.length == cExports.length;
  }

  void _verifyMir(
    MirFunction body,
    SsaPhase phase, {
    bool forwardOnly = false,
    bool closed = false,
  }) {
    if (_signatures case final signatures?) {
      verifyMir(
        body,
        phase,
        signatures,
        forwardOnly: forwardOnly,
        closed: closed,
      );
    }
  }

  void _nameFunctions() {
    for (final body in _functions.values) {
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is ClassTag) _tagReaders.add(body.declaration);
          if (op is StringLiteral) {
            _literals.putIfAbsent(
              op.text,
              () => 'dartc.string.${_literals.length}',
            );
          }
        }
      }
    }
    for (final (i, declaration) in _functions.keys.indexed) {
      symbols[declaration] = 'ssa.$i.${declaration.name}';
    }
  }

  /// The entries with the bridge ABI and what they call, which together
  /// neither allocate, nor store references, nor keep state, nor use
  /// unbounded stack.
  Map<Declaration, MirFunction> _statelessBodies() {
    final candidates = placeInstances({
      for (final e in _functions.entries)
        if (e.value.bindingWords.isEmpty) e.key: e.value,
    });
    // A separately owned caller has its own collector, which neither knows the
    // objects allocated here nor the stores this code remembers.
    final bridge = {
      for (final e in candidates.entries)
        if (!_reachable(candidates, [e.key]).values.any(_usesHeap))
          e.key: e.value,
    };
    final boundedStack = _integerReturns(
      bridge.values,
      frameBytes: _IntegerFrames(bridge).of,
    ).boundedStack;
    bridge.removeWhere((id, _) => !boundedStack.contains(id));
    return bridge;
  }

  /// An executable whose reachable bodies can all be compiled here, or why it
  /// needs the existing compiler.
  Future<SsaCommandResult> command({
    required String identifier,
    required bool namesFunctions,
    required bool simplifies,
    bool collectsAlways = false,
    int? workers,
    SsaCodeContract? contract,
  }) async {
    final command = _command;
    if (command == null) {
      final element = entry;
      return _fallback(
        'the entry point falls outside the SSA executable subset',
        element == null ? null : declarationOf(element),
      );
    }
    final (:root, :needsCount) = command;
    final selected = _select([root]);
    final reached = _references(selected, [root]);
    final missing = reached
        .where(
          (id) => !selected.containsKey(id) && !libraryServices.contains(id),
        )
        .firstOrNull;
    if (missing != null) {
      return _fallback('SSA cannot emit ${missing.name}', missing);
    }
    final heap = _heapObjects(selected);
    final lineBytes = simplifies && reached.contains(consoleLine)
        ? maxUtf8Argument(
            reached.map((d) => selected[d]).nonNulls,
            consoleLine,
            0,
          )
        : null;
    final bindings = _bindingLayout(selected.values);
    final functions = await _compile(
      [root],
      selected,
      bindings: bindings,
      constantResults: simplifies ? constantServiceResults(reached) : const {},
      simplifies: simplifies,
      heapCalls: heap.isEmpty ? noHeapCalls : _heapCalls(selected),
      workers: workers,
      onBatch: contract?.onBatch,
    );
    contract?.checkBodies(this, functions);
    return SsaCommandImage(
      linkCommand(
        functions,
        root,
        (declaration) => symbols[declaration] ?? serviceSymbol(declaration),
        needsCount: needsCount,
        lineBytes: lineBytes,
        identifier: identifier,
        namesFunctions: namesFunctions,
        literals: _literals,
        bindingBytes: bindings.length * 8,
        layouts: heap.isEmpty ? null : _heapLayouts(heap, _layouts),
        collectsAlways: collectsAlways,
      ),
    );
  }

  /// Where and why [declaration] was left out, or [reason] at its name.
  SsaCommandFallback _fallback(String reason, Declaration? declaration) {
    if (declaration == null) return SsaCommandFallback(reason);
    if (_refusals[declaration] case final node?) {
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
    final fragment = (_declarations[declaration] ?? entry)?.firstFragment;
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

  /// Builds stateless integer callees named by an independently owned caller.
  Future<List<Fragment>> compileBridge(
    Iterable<String> names, {
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) {
    final imports = names.toSet();
    final roots = _bridgeEntries.where((id) => imports.contains(symbols[id]));
    return _compile(
      roots.toList(),
      _reachable(_bridge, roots),
      simplifies: simplifies,
      workers: workers,
      onBatch: onBatch,
    );
  }

  /// Writes a library only when this compiler owns all of its C entries.
  Future<Uint8List?> library({
    String? archive,
    required bool simplifies,
    int? workers,
    SsaObjectContract? contract,
  }) async {
    if (!_ownsCEntries) return null;
    final entries = exports.keys;
    final bodies = _select(entries);
    if (!_closed(bodies, entries) || bodies.values.any(_allocates)) {
      return null;
    }
    final out = await _compileSelection(
      entries,
      bodies,
      simplifies: simplifies,
      workers: workers,
      onBatch: contract?.onBatch,
    );
    contract?.checkBodies(this, out.fragments);
    final object = writeObject(out);
    return archive == null
        ? object
        : writeArchive(object, '$archive.o', out.exports.values);
  }

  /// Compiles explicitly selected bodies with their own immutable layout.
  Future<CompiledFunctions> compile({
    Iterable<Declaration> roots = const [],
    bool includeExports = true,
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    final selected = {if (includeExports) ...exports.keys, ...roots};
    final bodies = _select(selected);
    if (!_closed(bodies, selected)) {
      throw UnsupportedError(
        'Not supported yet: the selected native bodies are not closed.',
      );
    }
    if (bodies.values.any(_allocates)) {
      throw UnsupportedError('Not supported yet: heap objects in a library.');
    }
    return _compileSelection(
      selected,
      bodies,
      simplifies: simplifies,
      workers: workers,
      onBatch: onBatch,
    );
  }

  Future<CompiledFunctions> _compileSelection(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    final layout = _bindingLayout(bodies.values);
    final fragments = await _compile(
      roots.toList(),
      bodies,
      bindings: layout,
      simplifies: simplifies,
      workers: workers,
      onBatch: onBatch,
    );
    final (:total, :pure, boundedStack: _) = _integerReturns(bodies.values);
    return (
      fragments: fragments,
      bindingBytes: 8 * layout.length,
      exports: {for (final id in roots) id: ?exports[id]},
      total: total,
      pure: pure,
    );
  }

  Future<List<Fragment>> _compile(
    List<Declaration> pending,
    Map<Declaration, MirFunction> bodies, {
    Map<BindingWord, int> bindings = const {},
    required bool simplifies,
    Map<Declaration, MirOp> constantResults = const {},
    HeapCalls heapCalls = noHeapCalls,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    if (workers != null && workers < 1) {
      throw RangeError.range(workers, 1, null, 'workers');
    }
    final leaves = simplifies ? LeafInliner(bodies) : null;
    final needsClassTags = !simplifies || _tagReaders.any(bodies.containsKey);
    final reached = <Declaration, MirFunction>{};
    var values = 0;
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = bodies[declaration]!;
      values += body.valueLimit;
      final next = (leaves?.inline(body, maxValues: _maxMirValues) ?? body)
          .foldCalls(constantResults);
      if (!identical(next, body)) {
        _verifyMir(next, .libraryOptimization, closed: true);
      }
      reached[declaration] = next;
      pending.addAll(next.callees.where(bodies.containsKey));
    }
    final ordered = [
      for (final declaration in bodies.keys) ?reached[declaration],
    ];
    if (ordered.isEmpty) return [];
    final limit =
        workers ??
        (values ~/ _valuesPerWorker).clamp(1, Platform.numberOfProcessors);
    final count = limit.clamp(1, ordered.length);
    Future<List<Fragment>> run(int index) async {
      final bodies = count == 1
          ? ordered
          : [for (var i = index; i < ordered.length; i += count) ordered[i]];
      final names = count == 1
          ? symbols
          : <Declaration, String>{
              for (final body in bodies)
                body.declaration: symbols[body.declaration]!,
              for (final body in bodies)
                for (final callee in body.callees) callee: ?symbols[callee],
            };
      final batch = _Batch(
        bodies,
        names,
        _literals,
        bindings,
        simplifies,
        needsClassTags,
        heapCalls,
        _signatures,
      );
      final (worker, fragments) = await Isolate.run(
        batch.compileMacosArm64,
        debugName: 'dartc-worker-${index + 1}',
      );
      onBatch?.call(worker, fragments);
      return fragments;
    }

    if (count == 1) return run(0);
    final batches = await Future.wait([for (var i = 0; i < count; i++) run(i)]);
    return [
      for (var i = 0; i < ordered.length; i++) batches[i % count][i ~/ count],
    ];
  }

  /// The object with the same binding offsets used during instruction selection.
  Uint8List writeObject(CompiledFunctions compilation) {
    return writeLibraryObject(
      compilation.fragments,
      ScalarEntries(compilation.exports, symbols, _abis, compilation.pure),
      bindingBytes: compilation.bindingBytes,
      allReturn: compilation.exports.keys.every(compilation.total.contains),
    );
  }
}

bool _closed(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) => _references(bodies, roots).every(bodies.containsKey);

/// The MIR and symbol bindings needed by one target worker.
final class _Batch(
  final List<MirFunction> bodies,
  final Map<Declaration, String> symbols,
  final Map<String, String> literals,
  final Map<BindingWord, int> bindings,
  final bool simplifies,
  final bool needsClassTags,
  final HeapCalls heapCalls,
  final Map<Declaration, int>? signatures,
) {
  String symbol(Declaration declaration) =>
      symbols[declaration] ?? serviceSymbol(declaration);

  (String?, List<Fragment>) compileMacosArm64() =>
      (Isolate.current.debugName, bodies.map(_compile).toList());

  Fragment _compile(MirFunction body) {
    final mir = simplifies ? body.optimize() : body;
    final checked = signatures;
    if (checked != null && !identical(mir, body)) {
      verifyMir(mir, .functionOptimization, checked, closed: true);
    }
    final lir = mir.lower(
      literal: (s) => literals[s]!,
      symbol: symbol,
      bindings: bindings,
      needsClassTags: needsClassTags,
      heapCalls: heapCalls,
    );
    if (checked != null) verifyLir(lir, checked);
    return compileFunction(lir, symbols[body.declaration]!, symbol);
  }
}

/// What a native code fixture requires this compiler to produce.
final class SsaCodeContract({
  required final Set<Declaration> requiredBodies,
  final bool allowsLegacy = false,
  final void Function(String?, List<Fragment>)? onBatch,
}) {
  /// Refuses machine code from the existing compiler unless it is allowed.
  void beforeLegacyCode() {
    if (!allowsLegacy) {
      throw StateError('This object must not generate legacy machine code.');
    }
  }

  /// Refuses [fragments] of [plan] that leave out a required body.
  void checkBodies(ObjectPlan plan, Iterable<Fragment> fragments) {
    final emitted = {for (final fragment in fragments) fragment.symbol};
    for (final body in requiredBodies) {
      final symbol = plan.symbols[body] ?? plan.bridgeSymbols[body];
      if (emitted.contains(symbol)) continue;
      throw StateError(
        'The new backend did not emit ${body.name} in ${body.library}.',
      );
    }
  }
}

/// Ownership requirements for an object or static library.
typedef SsaObjectContract = SsaCodeContract;

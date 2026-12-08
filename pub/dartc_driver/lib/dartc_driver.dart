import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show LibraryElement, TopLevelFunctionElement;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ffi/dartc_ffi.dart' show IntegerAbi;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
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
export 'package:dartc_linker/dartc_linker.dart' show linkArm64Text;
export 'package:dartc_object/dartc_object.dart'
    show CallSite, Fragment, TextSection;

part 'src/binding_flow.dart';
part 'src/bindings.dart';
part 'src/initializer_summary.dart';
part 'src/returns.dart';

// Lowering can add a selection per block parameter, a conversion buffer or
// one binding base per block accessing a variable.
final _maxMirValues = maxValues ~/ 2;

// Minimum original MIR values per automatic worker, measured in bench/compiler.
const _valuesPerWorker = 128;

/// The native bodies and the storage and entries selected for this compilation.
typedef CompiledFunctions = ({
  List<Fragment> fragments,
  int bindingBytes,
  Map<Declaration, String> exports,
  Set<Declaration> total,
  Set<Declaration> pure,
});

/// The closed groups of native functions the front-end isolate can build from
/// the resolved libraries. Mixed callers can enter through the integer ABI.
final class ObjectPlan(
  Iterable<CompilationUnit> units, {
  TopLevelFunctionElement? entry,
  Iterable<CompilationUnit> Function(LibraryElement)? sdkUnits,
  final Never Function(BindingInitializer, String)? refuseInitializer,
}) {
  final _functions = <Declaration, MirFunction>{};
  late final Map<Declaration, BindingInitializer> _initializers;
  late final Set<Declaration> _integerAbi;
  late final Set<Declaration> _guards;

  final _abis = <Declaration, IntegerAbi>{};
  final _literals = <String, String>{};
  ({Declaration root, bool needsCount})? _command;

  /// The native symbol of each candidate, before choosing the artifact roots.
  final symbols = <Declaration, String>{};

  /// The C name of each exported function.
  final exports = <Declaration, String>{};

  late final _bridge = _statelessBodies();

  /// Integer entries that do not share any state with a separately owned artifact.
  late final Map<Declaration, String> bridgeSymbols = .unmodifiable({
    for (final id in _bridge.keys) id: symbols[id]!,
  });

  this {
    final mir = buildLibraryMir(
      units,
      entry: entry,
      sdkUnits: sdkUnits,
      services: entry == null ? const {} : libraryServices,
    );
    var needsCount = false;
    for (final body in mir.functions) {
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
    _integerAbi = mir.integerAbi;
    _guards = mir.guarded;
    if (mir.command case final root?) {
      _command = (root: root, needsCount: needsCount);
    }
    _nameFunctions(mir);
  }

  void _nameFunctions(LibraryMir mir) {
    for (final body in _functions.values) {
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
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
      if (mir.exports[declaration] case final name?) {
        exports[declaration] = name;
        _abis[declaration] = mir.exportAbis[declaration]!;
      }
    }
  }

  Map<Declaration, MirFunction> _statelessBodies() {
    final bridge = {
      for (final e in _functions.entries)
        if (_integerAbi.contains(e.key) && e.value.bindingWords.isEmpty)
          e.key: e.value,
    };
    final total = _integerReturns(bridge.values).total;
    bridge.removeWhere((id, _) => _guards.contains(id) && !total.contains(id));
    final users = <Declaration, List<Declaration>>{};
    final removed = <Declaration>[];
    for (final body in bridge.values) {
      for (final callee in body.callees) {
        (users[callee] ??= []).add(body.declaration);
        if (!bridge.containsKey(callee)) removed.add(callee);
      }
    }
    while (removed.isNotEmpty) {
      for (final user in users.remove(removed.removeLast()) ?? const []) {
        if (bridge.remove(user) != null) removed.add(user);
      }
    }
    return bridge;
  }

  /// An executable whose reachable Dart bodies can all be compiled here.
  Future<Uint8List?> command({
    required String identifier,
    required bool namesFunctions,
    required bool simplifies,
    int? workers,
  }) async {
    final command = _command;
    if (command == null) return null;
    final (:root, :needsCount) = command;
    final selected = _select([root]);
    if (!_closed(selected, [root], services: libraryServices)) return null;
    final reached = _references(selected, [root]);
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
      workers: workers,
    );
    return linkCommand(
      functions,
      root,
      (declaration) => symbols[declaration] ?? serviceSymbol(declaration),
      needsCount: needsCount,
      lineBytes: lineBytes,
      identifier: identifier,
      namesFunctions: namesFunctions,
      literals: _literals,
      bindingBytes: bindings.length * 8,
    );
  }

  /// Builds stateless integer callees named by an independently owned caller.
  Future<List<Fragment>> compileBridge(
    Iterable<String> names, {
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) {
    final imports = names.toSet();
    final roots = bridgeSymbols.keys.where(
      (id) => imports.contains(symbols[id]),
    );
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
    required Set<Declaration> entries,
    String? archive,
    required bool simplifies,
    int? workers,
    SsaObjectContract? contract,
  }) async {
    if (!entries.every(exports.containsKey)) return null;
    final bodies = _select(entries);
    if (!_closed(bodies, entries)) return null;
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
    final (:total, :pure) = _integerReturns(bodies.values);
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
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    if (workers != null && workers < 1) {
      throw RangeError.range(workers, 1, null, 'workers');
    }
    final leaves = simplifies ? LeafInliner(bodies) : null;
    final reached = <Declaration, MirFunction>{};
    var values = 0;
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = bodies[declaration]!;
      values += body.valueLimit;
      final next = (leaves?.inline(body, maxValues: _maxMirValues) ?? body)
          .foldCalls(constantResults);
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
      final batch = _Batch(bodies, names, _literals, bindings, simplifies);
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
      IntegerEntries(compilation.exports, symbols, _abis, compilation.pure),
      bindingBytes: compilation.bindingBytes,
      allReturn: compilation.exports.keys.every(compilation.total.contains),
    );
  }
}

bool _closed(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots, {
  Set<Declaration> services = const {},
}) => _references(
  bodies,
  roots,
).every((d) => bodies.containsKey(d) || services.contains(d));

/// The MIR and symbol bindings needed by one target worker.
final class _Batch(
  final List<MirFunction> bodies,
  final Map<Declaration, String> symbols,
  final Map<String, String> literals,
  final Map<BindingWord, int> bindings,
  final bool simplifies,
) {
  String symbol(Declaration declaration) =>
      symbols[declaration] ?? serviceSymbol(declaration);

  (String?, List<Fragment>) compileMacosArm64() => (
    Isolate.current.debugName,
    [
      for (final body in bodies)
        compileFunction(
          (simplifies ? body.optimize() : body).lower(
            literal: (s) => literals[s]!,
            symbol: symbol,
            bindings: bindings,
          ),
          symbols[body.declaration]!,
          symbol,
        ),
    ],
  );
}

/// What a native object fixture requires this compiler to produce.
final class SsaObjectContract({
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
      if (emitted.contains(plan.symbols[body])) continue;
      throw StateError(
        'The new backend did not emit ${body.name} in ${body.library}.',
      );
    }
  }
}

import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show AstNode, CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show LibraryElement, TopLevelFunctionElement;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ffi/dartc_ffi.dart' show IntegerAbi;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/initialization.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

export 'package:dartc_aarch64/dartc_aarch64.dart'
    show arm64Stubs, arm64StubBytes;
export 'package:dartc_object/bytes.dart' show ByteWriter;
export 'package:dartc_macos/dartc_macos.dart' show macosRecursiveMutex;
export 'package:dartc_macos/format.dart';
export 'package:dartc_ffi/dartc_ffi.dart';
export 'package:dartc_frontend/dartc_frontend.dart' show declarationOf;
export 'package:dartc_ir/ssa.dart' show Declaration;
export 'package:dartc_linker/dartc_linker.dart' show linkArm64Text;
export 'package:dartc_object/dartc_object.dart'
    show CallSite, Fragment, TextSection;
export 'package:dartc_runtime/dartc_runtime.dart'
    show bindingData, hostDepth, hostEnter, hostLeave;

part 'src/bindings.dart';

// Lowering can add a selection per block parameter, a conversion buffer or
// one binding base per block accessing a variable.
final _maxMirValues = maxValues ~/ 2;

// Minimum original MIR values per automatic worker, measured in bench/compiler.
const _valuesPerWorker = 128;

/// Selects the symbol for a mixed binding access at its Dart read site.
typedef BindingSymbol = String? Function(Declaration accessor, AstNode? read);

/// The native bodies and the storage and entries selected for this compilation.
typedef CompiledFunctions = ({
  List<Fragment> fragments,
  int bindingBytes,
  Map<Declaration, String> exports,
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
  final _rejectedInitializers = <Declaration, (BindingInitializer, String)>{};
  final _recursiveInitializers = <Declaration, BindingInitializer>{};

  final _initializerFrames = <Declaration, int>{};
  late final _initializerLeaves = LeafInliner(_functions);
  late final AssignedBindings _assigned;
  final _boundReaders = <Declaration, Declaration>{};

  String? bindingSymbol(Declaration accessor, AstNode? read) {
    if (_boundReaders[accessor] case final reader?) {
      if (read != null && _assigned.before(read, accessor)) {
        return symbols[reader];
      }
    }
    _checkBinding(accessor);
    return symbols[accessor];
  }

  void _checkBinding(Declaration accessor) {
    if (_rejectedInitializers[accessor] case (final init, final reason)) {
      _refuse(init, reason);
    }
    if (_recursiveInitializers[accessor] case final init?) {
      _checkReentry(accessor, init, null);
    }
  }

  Never _refuse(BindingInitializer init, String reason) {
    final message = 'Not supported yet: $reason.';
    if (refuseInitializer case final refuse?) refuse(init, message);
    throw UnsupportedError(
      '${init.path}:${init.line}:${init.column}: $message',
    );
  }

  final _abis = <Declaration, IntegerAbi>{};
  final _literals = <String, String>{};
  ({Declaration root, bool needsCount})? _command;

  /// The symbol of each function, by which code compiled elsewhere calls it.
  final symbols = <Declaration, String>{};

  /// The C name of each exported function.
  final exports = <Declaration, String>{};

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
    _assigned = mir.assigned;
    _checkInitializers(mir, entry);
    _closeCalls();
    if (mir.command case final root? when _functions.containsKey(root)) {
      _command = (root: root, needsCount: needsCount);
    } else if (entry != null) {
      // Mixed callers use the existing object representation.
      _functions.removeWhere((key, _) => !mir.integerAbi.contains(key));
      _closeCalls(allowServices: false);
    }
    _nameFunctions(mir);
    _nameBoundReaders(mir);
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

  void _closeCalls({bool allowServices = true}) {
    // Each round leaves out a function, or ends.
    for (var count = -1; count != _functions.length;) {
      count = _functions.length;
      _functions.removeWhere(
        (_, body) => body.callees.any(
          (c) =>
              !_functions.containsKey(c) &&
              (!allowServices || !libraryServices.contains(c)),
        ),
      );
    }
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
    final reached = _references([root]);
    final lineBytes = simplifies && reached.contains(consoleLine)
        ? maxUtf8Argument(
            reached.map((d) => _functions[d]).nonNulls,
            consoleLine,
            0,
          )
        : null;
    final bindings = _bindingsFor([root]);
    final functions = await _compile(
      [root],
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

  Set<Declaration> _references(
    Iterable<Declaration> roots, {
    Declaration? stopBefore,
  }) {
    final visited = <Declaration>{}, pending = roots.toList();
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (next != stopBefore && visited.add(next)) {
        pending.addAll(_functions[next]?.callees ?? const []);
      }
    }
    return visited;
  }

  /// Declarations referenced by symbols in a separately compiled caller.
  Iterable<Declaration> referencedBy(Iterable<String> names) {
    final needed = names.toSet();
    return [
      for (final MapEntry(:key, :value) in symbols.entries)
        if (needed.contains(value)) key,
    ];
  }

  /// Compiles the functions that [roots] and any requested exports reach, using
  /// at most [workers] isolates. By default, MIR size and the host CPU count
  /// determine the batch count. [onBatch] observes a worker's finished fragments.
  /// The returned fragments follow the order of the declarations.
  Future<CompiledFunctions> compile({
    Iterable<Declaration> roots = const [],
    bool includeExports = true,
    MixedBindings? mixed,
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    final selected = [if (includeExports) ...exports.keys, ...roots];
    if (_recursiveInitializers.isNotEmpty &&
        (mixed != null ||
            !includeExports ||
            selected.length != exports.length)) {
      _checkSelectedReentry(selected, mixed: mixed != null);
    }
    final exposed = {for (final id in selected) id: ?exports[id]};
    final layout = mixed?._offsets ?? _bindingsFor(selected);
    final fragments = await _compile(
      selected,
      bindings: layout,
      mixed: mixed != null,
      simplifies: simplifies,
      workers: workers,
      onBatch: onBatch,
    );
    return (
      fragments: fragments,
      bindingBytes: 8 * layout.length,
      exports: exposed,
    );
  }

  Future<List<Fragment>> _compile(
    List<Declaration> pending, {
    required Map<BindingWord, int> bindings,
    bool mixed = false,
    required bool simplifies,
    Map<Declaration, MirOp> constantResults = const {},
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    if (workers != null && workers < 1) {
      throw RangeError.range(workers, 1, null, 'workers');
    }
    final leaves = simplifies ? LeafInliner(_functions) : null;
    final reached = <Declaration, MirFunction>{};
    var values = 0;
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = _functions[declaration]!;
      values += body.valueLimit;
      final next = (leaves?.inline(body, maxValues: _maxMirValues) ?? body)
          .foldCalls(constantResults);
      reached[declaration] = next;
      pending.addAll(next.callees.where(_functions.containsKey));
    }
    final ordered = [
      for (final declaration in _functions.keys) ?reached[declaration],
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
        mixed,
        simplifies,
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
      _entries(compilation.exports),
      bindingBytes: compilation.bindingBytes,
      allReturn: compilation.exports.keys.every(_returns.total.contains),
    );
  }

  late final _returns = returningIntegerFunctions(_functions.values);

  IntegerEntries _entries(Map<Declaration, String> exposed) =>
      IntegerEntries(exposed, symbols, _abis, _returns.pure);

  /// The same C ABI, with admission supplied by this artifact's shared runtime.
  ({List<Fragment> wrappers, Map<String, String> names}) mixedEntries({
    required bool runsEvents,
    required String? rootIsolate,
  }) {
    final entries = _entries(exports)
      ..mixed(runsEvents: runsEvents, rootIsolate: rootIsolate);
    return (wrappers: entries.wrappers, names: entries.names);
  }
}

/// The MIR and symbol bindings needed by one target worker.
final class _Batch(
  final List<MirFunction> bodies,
  final Map<Declaration, String> symbols,
  final Map<String, String> literals,
  final Map<BindingWord, int> bindings,
  final bool mixed,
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
            mixed: mixed,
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

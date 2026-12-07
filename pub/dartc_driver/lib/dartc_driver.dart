import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';

export 'package:dartc_frontend/dartc_frontend.dart' show declarationOf;
export 'package:dartc_ir/ssa.dart' show Declaration;
export 'package:dartc_object/dartc_object.dart' show CallSite, Fragment;

// Lowering adds at most one selection per block parameter.
final _maxMirValues = maxValues ~/ 2;

// Minimum original MIR values per automatic worker, measured in bench/compiler.
const _valuesPerWorker = 128;

/// The functions this compiler can build from the resolved libraries of one
/// macOS ARM64 object. Their bodies call only other supported bodies and need
/// no runtime. The front-end isolate builds their MIR.
final class ObjectPlan(Iterable<CompilationUnit> units) {
  final _functions = <Declaration, MirFunction>{};

  /// The symbol of each function, by which code compiled elsewhere calls it.
  final symbols = <Declaration, String>{};

  /// The C name of each exported function.
  final exports = <Declaration, String>{};

  this {
    final (:functions, :exports) = buildLibraryMir(units);
    _functions.addAll({
      for (final function in functions)
        if (function.parameters.length <= maxParameters &&
            function.valueLimit <= _maxMirValues)
          function.declaration: function,
    });
    // Each round leaves out a function, or ends.
    for (var count = -1; count != _functions.length;) {
      count = _functions.length;
      _functions.removeWhere(
        (_, function) =>
            function.callees.any((c) => !_functions.containsKey(c)),
      );
    }
    for (final (i, declaration) in _functions.keys.indexed) {
      symbols[declaration] = 'ssa.$i.${declaration.name}';
      if (exports[declaration] case final name?) {
        this.exports[declaration] = name;
      }
    }
  }

  /// Compiles the functions that the exports and [roots] reach, using at most
  /// [workers] isolates. By default, MIR size and the host CPU count determine
  /// the batch count. [onBatch] observes a worker's finished fragments.
  /// The returned fragments follow the order of the declarations.
  Future<List<Fragment>> compile({
    Iterable<Declaration> roots = const [],
    required bool simplifies,
    int? workers,
    void Function(String?, List<Fragment>)? onBatch,
  }) async {
    if (workers != null && workers < 1) {
      throw RangeError.range(workers, 1, null, 'workers');
    }
    final leaves = simplifies ? LeafInliner(_functions) : null;
    final reached = <Declaration, MirFunction>{};
    final pending = [...exports.keys, ...roots];
    var values = 0;
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = _functions[declaration]!;
      values += body.valueLimit;
      final next = leaves?.inline(body, maxValues: _maxMirValues) ?? body;
      reached[declaration] = next;
      pending.addAll(next.callees);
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
                for (final callee in body.callees) callee: symbols[callee]!,
            };
      final batch = _Batch(bodies, names, simplifies);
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

  /// The object of [fragments], in which C calls the exports by their names.
  Uint8List writeObject(List<Fragment> fragments) =>
      writeMachoObject(fragments, {
        for (final MapEntry(:key, :value) in exports.entries)
          value: symbols[key]!,
      });
}

/// The MIR and symbol bindings needed by one target worker.
final class _Batch(
  final List<MirFunction> bodies,
  final Map<Declaration, String> symbols,
  final bool simplifies,
) {
  (String?, List<Fragment>) compileMacosArm64() => (
    Isolate.current.debugName,
    [
      for (final body in bodies)
        compileFunction(
          (simplifies ? body.optimize() : body).lower(),
          symbols[body.declaration]!,
          (callee) => symbols[callee]!,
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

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

/// What this compiler builds of one library for a macOS ARM64 object, decided
/// in the front-end isolate that resolved its units: the functions whose bodies
/// it supports and that call only each other. They neither allocate, throw
/// nor call code compiled elsewhere, so they need no runtime.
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

  /// Compiles the functions that the exports and [roots] reach on one
  /// compiler worker. The fragments follow the order of the declarations.
  Future<List<Fragment>> compile({
    Iterable<Declaration> roots = const [],
    required bool simplifies,
  }) {
    final leaves = simplifies ? LeafInliner(_functions) : null;
    final reached = <Declaration, MirFunction>{};
    final pending = [...exports.keys, ...roots];
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = _functions[declaration]!;
      final next = leaves?.inline(body, maxValues: _maxMirValues) ?? body;
      reached[declaration] = next;
      pending.addAll(next.callees);
    }
    final batch = [
      for (final declaration in _functions.keys) ?reached[declaration],
    ];
    final symbols = {...this.symbols};
    return Isolate.run(
      () => [
        for (final function in batch)
          compileFunction(
            (simplifies ? function.optimize() : function).lower(),
            symbols[function.declaration]!,
            (callee) => symbols[callee]!,
          ),
      ],
    );
  }

  /// The object of [fragments], in which C calls the exports by their names.
  Uint8List writeObject(List<Fragment> fragments) =>
      writeMachoObject(fragments, {
        for (final MapEntry(:key, :value) in exports.entries)
          value: symbols[key]!,
      });
}

/// What a native object fixture requires this compiler to produce.
final class SsaObjectContract({
  required final Set<Declaration> requiredBodies,
  final bool allowsLegacy = false,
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

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/hir.dart';

import 'calls.dart';
import 'dead.dart';
import 'facts.dart' show classesOfMade;
import 'literals.dart';
import 'rewriter.dart';
import 'scalar.dart';
import 'threading.dart';

/// How often each function is made anew.
const _rounds = 2;

/// Makes [module] do the same with less, by what is [enabled].
///
/// Its functions change; what is not needed any more is not in the result.
HirModule optimizeProgram(
  HirModule module, {
  Iterable<HirFunction> additionalRoots = const [],
  Set<Optimization> enabled = const {...Optimization.values},
}) {
  if (!enabled.any((option) => option != Optimization.foldLir)) return module;
  final calls = Calls(
    module,
    additionalRoots: additionalRoots,
    devirtualizes: enabled.contains(Optimization.devirtualize),
    inlinesSmall: enabled.contains(Optimization.inline),
    decidesTypes: enabled.contains(Optimization.decideTypes),
    exposesFields: enabled.contains(Optimization.scalarReplace),
  );
  final literals = calls.devirtualizes
      ? proveLiterals(module, additionalRoots)
      : null;
  for (var round = 0; round < _rounds; round++) {
    final receivers = round > 0 && calls.devirtualizes
        ? receiverClasses(module)
        : const <HirFunction, HirClass?>{};
    for (final function in calleesFirst(module)) {
      threadJumps(function.blocks);
      final blocks = removeDead(
        rewrite(
          function,
          module,
          calls,
          receivers[function],
          round == 0 ? literals?.calls ?? const {} : const {},
          round == 0 ? literals?.booleans[function] ?? const {} : const {},
        ).first,
      );
      function.redefine(
        enabled.contains(Optimization.scalarReplace)
            ? replaceLocalObjects(blocks)
            : blocks,
      );
      calls.changed(function);
    }
  }
  return _withoutUnused(module, additionalRoots);
}

/// [module] with only the functions that can be called.
HirModule _withoutUnused(
  HirModule module,
  Iterable<HirFunction> additionalRoots,
) {
  final found = <HirFunction>{};
  final pending = <HirFunction>[];
  void need(HirFunction? function) {
    if (function != null && found.add(function)) pending.add(function);
  }

  entryPoints(module).forEach(need);
  additionalRoots.forEach(need);
  final live = _Dispatch(module, need);
  if (module.integers case final integers?) live.instantiate(integers);
  module.sealedTypes.keys.forEach(live.constant);
  for (final global in module.globals) {
    live.constant(global.initial);
  }
  while (pending.isNotEmpty) {
    for (final block in pending.removeLast().blocks) {
      block.instructions.forEach(live.visit);
      if (block.terminator case HirInvoke(:final call)) live.visit(call);
    }
  }
  final dispatch = {
    for (final MapEntry(:key, :value) in module.dispatch.entries)
      if (live.rows[key] case final selected?)
        key: {
          for (final entry in value.entries)
            if (live.classes.contains(entry.key) &&
                selected.containsKey(entry.key))
              entry.key: entry.value,
        },
  };
  return HirModule(
    module.main,
    module.functions.where(found.contains),
    classes: _orderClasses(module.classes, dispatch.values),
    dispatch: dispatch,
    globals: module.globals,
    tests: module.tests,
    likely: {
      for (final MapEntry(:key, :value) in module.likely.entries)
        if (dispatch[key] case final row?)
          key: value.where(row.containsKey).toList(),
    },
    integers: module.integers,
    allocate: module.allocate,
    remember: module.remember,
    raise: module.raise,
    stackOverflow: module.stackOverflow,
    uncaught: module.uncaught,
    callback: module.callback,
    api: module.api,
    spawned: module.spawned,
    handleImmediateKill: module.handleImmediateKill,
    exports: module.exports,
    eventLoop: module.eventLoop,
    isInstance: module.isInstance,
    sealedTypes: module.sealedTypes,
    hasStringOperations: module.hasStringOperations,
    hasNativeMessageEntry: module.hasNativeMessageEntry,
  );
}

/// Neighboring class numbers share the largest dispatch rows first. This
/// keeps row displacement compact without adding a load at a virtual call.
Iterable<HirClass> _orderClasses(
  List<HirClass> classes,
  Iterable<Map<HirClass, HirFunction>> dispatch,
) {
  final rows =
      [
        for (final (index, row) in dispatch.indexed)
          if (row.length > 1 && row.length < classes.length) (index, row),
      ]..sort((a, b) {
        final size = b.$2.length.compareTo(a.$2.length);
        return size == 0 ? a.$1.compareTo(b.$1) : size;
      });
  if (rows.isEmpty) return classes;
  final index = {for (final (i, c) in classes.indexed) c: i};
  final selectors = [for (final _ in classes) <int>[]];
  for (final (rank, (_, row)) in rows.indexed) {
    for (final c in row.keys) {
      selectors[index[c]!].add(rank);
    }
  }
  final order = List.generate(classes.length, (i) => i)
    ..sort((a, b) {
      final x = selectors[a], y = selectors[b];
      for (var i = 0; i < x.length && i < y.length; i++) {
        if (x[i] != y[i]) return x[i].compareTo(y[i]);
      }
      final size = y.length.compareTo(x.length);
      return size == 0 ? a.compareTo(b) : size;
    });
  return order.map((i) => classes[i]);
}

/// A dispatch entry needs an instantiated class and a call that may receive it.
final class _Dispatch(
  final HirModule module,
  final void Function(HirFunction) need,
) {
  final classes = <HirClass>{};
  final rows = <HirSelector, Map<HirClass, HirFunction>>{};
  final _bounds = <(HirSelector, HirTypeTest)>{};
  final _constants = <HirConstObject>{};
  final _waiting = <HirClass, List<HirFunction>>{};

  void instantiate(HirClass target) {
    if (classes.add(target)) _waiting.remove(target)?.forEach(need);
  }

  void constant(Object? value) {
    if (value is! HirConstObject || !_constants.add(value)) return;
    instantiate(value.target);
    value.fields.values.forEach(constant);
    if (value.target.elements == .references) value.elements?.forEach(constant);
  }

  void _call(HirVirtualCall call) {
    final HirVirtualCall(:selector, :receiver, :bound) = call;
    final row = module.dispatch[selector]!, previous = rows[selector];
    if (identical(previous, row)) return;
    var possible = classesOfMade(receiver);
    if (possible == null && bound != null) {
      if (!_bounds.add((selector, bound))) return;
      possible = module.tests[bound]!;
    }
    if (possible == null) {
      rows[selector] = row;
      row.forEach((class_, function) {
        if (previous?.containsKey(class_) != true) _entry(class_, function);
      });
      return;
    }
    final selected = rows[selector] ??= {};
    final candidates = possible.length < row.length
        ? possible
        : row.keys.where(possible.contains);
    for (final class_ in candidates) {
      if (row[class_] case final function? when !selected.containsKey(class_)) {
        selected[class_] = function;
        _entry(class_, function);
      }
    }
  }

  void _entry(HirClass class_, HirFunction function) {
    if (classes.contains(class_)) {
      need(function);
    } else {
      (_waiting[class_] ??= []).add(function);
    }
  }

  void visit(HirInstruction instruction) {
    switch (instruction) {
      case HirNew(:final target) ||
          HirNewArray(:final target) ||
          HirBox(:final target) ||
          HirClassNumber(:final target):
        instantiate(target);
      case HirStatic(:final object):
        constant(object);
      case HirCall(target: final HirFunction target):
        need(target);
      case HirVirtualCall():
        _call(instruction);
      default:
        break;
    }
  }
}

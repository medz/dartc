import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/hir.dart';

import 'calls.dart';
import 'dead.dart';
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
  Set<Optimization> enabled = const {...Optimization.values},
}) {
  if (!enabled.any((option) => option != Optimization.foldLir)) return module;
  final calls = Calls(
    module,
    devirtualizes: enabled.contains(Optimization.devirtualize),
    inlinesSmall: enabled.contains(Optimization.inline),
    decidesTypes: enabled.contains(Optimization.decideTypes),
    exposesFields: enabled.contains(Optimization.scalarReplace),
  );
  for (var round = 0; round < _rounds; round++) {
    for (final function in calleesFirst(module)) {
      threadJumps(function.blocks);
      final blocks = removeDead(rewrite(function, module, calls).first);
      function.redefine(
        enabled.contains(Optimization.scalarReplace)
            ? replaceLocalObjects(blocks)
            : blocks,
      );
      calls.changed(function);
    }
  }
  return _withoutUnused(module);
}

/// [module] with only the functions that can be called.
HirModule _withoutUnused(HirModule module) {
  final found = <HirFunction>{};
  final pending = <HirFunction>[];
  void need(HirFunction? function) {
    if (function != null && found.add(function)) pending.add(function);
  }

  [
    module.main,
    module.allocate,
    module.remember,
    module.raise,
    module.stackOverflow,
    module.uncaught,
    module.callback,
    module.api,
    module.spawned,
    module.eventLoop,
    module.isInstance,
    ...module.exports.values,
  ].forEach(need);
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
  return HirModule(
    module.main,
    module.functions.where(found.contains),
    classes: module.classes,
    dispatch: {
      for (final MapEntry(:key, :value) in module.dispatch.entries)
        if (live.selectors.contains(key))
          key: {
            for (final entry in value.entries)
              if (live.classes.contains(entry.key)) entry.key: entry.value,
          },
    },
    globals: module.globals,
    tests: module.tests,
    likely: {
      for (final MapEntry(:key, :value) in module.likely.entries)
        if (live.selectors.contains(key))
          key: value.where(live.classes.contains).toList(),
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
    exports: module.exports,
    eventLoop: module.eventLoop,
    isInstance: module.isInstance,
    sealedTypes: module.sealedTypes,
  );
}

/// A dispatch entry becomes callable when both its selector and receiver class
/// have appeared. The search scans each row once, in either discovery order.
final class _Dispatch(
  final HirModule module,
  final void Function(HirFunction) need,
) {
  final classes = <HirClass>{}, selectors = <HirSelector>{};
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
      case HirVirtualCall(:final selector) when selectors.add(selector):
        module.dispatch[selector]!.forEach((target, function) {
          if (classes.contains(target)) {
            need(function);
          } else {
            (_waiting[target] ??= []).add(function);
          }
        });
      default:
        break;
    }
  }
}

import 'package:dartc_compiler/hir.dart';

import 'cold.dart';
import 'facts.dart';
import 'return_classes.dart';
import 'rewriter.dart';

/// What a function calls, and others use.
Iterable<HirCalling> callsOf(HirFunction function) => [
  for (final block in function.blocks) ...[
    ...block.instructions.whereType<HirCalling>(),
    if (block.terminator case HirInvoke(:final call)) call,
  ],
];

/// The functions of [module] such that those that a function calls come before
/// it, apart from calls around.
List<HirFunction> calleesFirst(HirModule module) {
  final order = <HirFunction>[], visited = <HirFunction>{};
  for (final root in module.functions) {
    if (!visited.add(root)) continue;
    final stack = [(root, _targets(root).iterator)];
    while (stack.isNotEmpty) {
      final (function, next) = stack.last;
      if (!next.moveNext()) {
        order.add(function);
        stack.removeLast();
      } else if (visited.add(next.current)) {
        stack.add((next.current, _targets(next.current).iterator));
      }
    }
  }
  return order;
}

Iterable<HirFunction> _targets(HirFunction function) =>
    callsOf(function)
        .whereType<HirCall>()
        .map((call) => call.target)
        .whereType<HirFunction>();

/// The entry points that can be called from outside the program's HIR.
Set<HirFunction> entryPoints(HirModule module, {bool includeImports = true}) =>
    {
      if (includeImports)
        for (final function in module.functions)
          if (function.linkedAs != null) function,
      module.main,
      ?module.raise,
      ?module.stackOverflow,
      ?module.uncaught,
      ?module.callback,
      ?module.api,
      ?module.spawned,
      ?module.handleImmediateKill,
      ?module.eventLoop,
      ?module.isInstance,
      ?module.castTo,
      ...module.exports.values,
    };

/// The class of the first argument when every call supplies the same class.
Map<HirFunction, HirClass?> receiverClasses(HirModule module) {
  final receivers = <HirFunction, HirClass?>{};
  final forwarded = <HirFunction, Set<HirFunction>>{},
      pending = <HirFunction>[];
  void add(HirFunction target, HirClass? receiver) {
    if (target.parameters.firstOrNull != HirType.reference) return;
    if (receivers.containsKey(target)) {
      final old = receivers[target];
      if (old == null || old == receiver) return;
      receiver = null;
    }
    receivers[target] = receiver;
    pending.add(target);
  }

  for (final function in entryPoints(module)) {
    add(function, null);
  }
  for (final row in module.dispatch.values) {
    row.forEach((receiver, target) => add(target, receiver));
  }
  for (final caller in module.functions) {
    for (final call in callsOf(caller).whereType<HirCall>()) {
      final target = call.target;
      if (target is! HirFunction ||
          target.parameters.firstOrNull != HirType.reference) {
        continue;
      }
      final first = call.arguments.first;
      if (first == caller.entry.parameters.firstOrNull) {
        (forwarded[caller] ??= {}).add(target);
      } else {
        final classes = classesOfMade(first);
        add(target, classes?.length == 1 ? classes!.single : null);
      }
    }
  }
  // An unseen receiver can become one known class and then unknown.
  while (pending.isNotEmpty) {
    final caller = pending.removeLast();
    for (final target in forwarded[caller] ?? const <HirFunction>{}) {
      add(target, receivers[caller]);
    }
  }
  return receivers;
}

/// How much a function does, and the parameters that it branches on.
typedef _Shape = ({
  int size,
  bool hasCalls,
  bool callsWhenHot,
  List<int> tested,
  List<int> fields,
  List<int> lengths,
  HirClass? made,
  bool returns,
});

/// Replaces calls where only one function can be called, and small functions.
final class Calls(
  final HirModule _module, {
  required final bool devirtualizes,
  required final bool inlinesSmall,
  required final bool exposesFields,
  @override required final bool decidesTypes,
}) implements CallPolicy {
  /// The largest functions whose bodies replace calls, and the most functions
  /// one in the other.
  static const _small = 12, _simpler = 40, _depth = 6;

  late final _onlyTargets = {
    for (final MapEntry(key: selector, value: functions)
        in _module.dispatch.entries)
      if (functions.values.toSet() case final all when all.length == 1)
        selector: all.single,
  };

  /// How many classes are told apart before calls, and how many of many.
  static const _mostClasses = 3, _mostLikely = 2;

  late final _special = entryPoints(_module);

  static const Targets _unknown = (
    first: [],
    rest: null,
    isAll: false,
    guarded: false,
  );

  @override
  bool mayBeInteger(HirSelector selector) =>
      _module.dispatch[selector]!.containsKey(_module.integers);

  /// What calls on objects of classes that are not known call.
  final _targets = <(HirSelector, HirTypeTest?), Targets>{};

  @override
  Targets targetsOf(HirVirtualCall call, Set<HirClass>? classes) {
    if (!devirtualizes) return _unknown;
    final HirVirtualCall(:selector, :bound) = call;
    return classes == null
        ? _targets[(selector, bound)] ??= _targetsOf(selector, bound, null)
        : _targetsOf(selector, bound, classes);
  }

  Targets _targetsOf(
    HirSelector selector,
    HirTypeTest? bound,
    Set<HirClass>? classes,
  ) {
    if (_onlyTargets[selector] case final only?) {
      return (first: const [], rest: only, isAll: true, guarded: false);
    }
    final functions = _module.dispatch[selector]!;
    final possible = classes ?? (bound == null ? null : _module.tests[bound]!);
    if (possible != null) {
      final found = {for (final class_ in possible) class_: ?functions[class_]};
      if (found.values.toSet().length <= 1) {
        return (
          first: const [],
          rest: found.values.firstOrNull,
          isAll: true,
          guarded: false,
        );
      }
      // Classes that only implement the bound come and go with the rest of the
      // program: each is told apart only where that removes the call.
      if (classes == null && found.length <= _mostClasses) {
        return (
          first: [
            for (final MapEntry(:key, :value) in found.entries) (key, value),
          ],
          rest: null,
          isAll: true,
          guarded: true,
        );
      }
      if (found.length <= _mostClasses) {
        // The function of the most classes needs no test of them.
        final counts = <HirFunction, int>{};
        for (final function in found.values) {
          counts[function] = (counts[function] ?? 0) + 1;
        }
        final rest = counts.keys.reduce(
          (a, b) => counts[b]! >= counts[a]! ? b : a,
        );
        return (
          first: [
            for (final MapEntry(key: class_, value: function) in found.entries)
              if (function != rest) (class_, function),
          ],
          rest: rest,
          isAll: true,
          guarded: false,
        );
      }
    }
    final likely = _module.likely[selector] ?? const [];
    return (
      first: [
        for (final class_ in likely.take(_mostLikely))
          if (possible == null || possible.contains(class_))
            (class_, functions[class_]!),
      ],
      rest: null,
      isAll: false,
      guarded: false,
    );
  }

  @override
  bool inlines(
    HirFunction callee,
    List<HirFunction> around,
    bool Function(int parameter) isKnown,
    List<HirValue> arguments, {
    required bool cold,
    bool onlyLeaves = false,
  }) {
    if (!inlinesSmall || around.length > _depth || cold && !exposesFields) {
      return false;
    }
    if (around.contains(callee) ||
        _special.contains(callee) ||
        callee.staysCalled) {
      return false;
    }
    final shape = _shapeOf(callee);
    final size = shape.size, hasCalls = shape.hasCalls;
    if (onlyLeaves && shape.callsWhenHot) return false;
    bool isFresh(int i) => arguments[i] is HirNew;
    bool hasLength(int i) {
      final value = arguments[i];
      return value is HirNewArray ||
          value is HirStatic && value.object.elements != null;
    }

    // Functions without checks of the stack may have no calls of others.
    if (hasCalls && callee.checksStack && !around.first.checksStack) {
      return false;
    }
    // A body that only throws is as cold as the paths that lead to throws.
    if (cold || !shape.returns) {
      return exposesFields &&
          !hasCalls &&
          size <= _small &&
          shape.fields.any(isFresh);
    }
    if (size <= _small || size <= _simpler && shape.tested.any(isKnown)) {
      return true;
    }
    return exposesFields &&
        (shape.fields.any(isFresh) || shape.lengths.any(hasLength));
  }

  @override
  HirClass? resultClassOf(HirFunction callee, List<HirValue> arguments) =>
      exposesFields && devirtualizes
      ? _shapeOf(callee).made ?? _returns.of(callee, arguments)
      : null;

  final _returns = ReturnClasses();

  final _shapes = <HirFunction, _Shape>{};

  _Shape _shapeOf(HirFunction function) {
    final known = _shapes[function];
    if (known != null) return known;
    // Calls around of it tell nothing.
    _shapes[function] = (
      size: 1 << 20,
      hasCalls: true,
      callsWhenHot: true,
      tested: const [],
      fields: const [],
      lengths: const [],
      made: null,
      returns: true,
    );
    return _shapes[function] = _measure(function);
  }

  /// Forgets what [function] was before.
  void changed(HirFunction function) {
    _shapes.remove(function);
    _returns.changed(function);
  }

  _Shape _measure(HirFunction function) {
    const tooMuch = 1 << 20;
    final cold = coldBlocks(
      function.blocks,
      (block) => block.instructions.any(
        (i) => switch (i) {
          HirCall(target: final HirFunction target) => !_shapeOf(
            target,
          ).returns,
          _ => false,
        },
      ),
    );
    var size = 0, callsWhenHot = false;
    final fields = <HirValue, int>{
      for (final p in function.entry.parameters) p: 0,
    };
    Map<HirValue, int>? lengths;
    // An object that hot code only reads and writes gains from being local.
    final escaping = <HirValue>{};
    final results = <HirClass?>{};
    for (final block in function.blocks) {
      if (block.terminator case HirReturn(:final value)
          when exposesFields && function.result == .reference) {
        results.add(switch (value) {
          HirNew(:final target) || HirNewArray(:final target) => target,
          HirRefine(:final classes) when classes.length == 1 => classes.single,
          _ => null,
        });
      }
      final hot = !cold.contains(block);
      final end = block.terminator!;
      if (hot) {
        // A box is an allocation, which the caller may unbox again.
        callsWhenHot |=
            end is HirInvoke ||
            block.instructions.any((i) => i is HirCalling && i is! HirBox);
        escaping
          ..addAll(end.inputs)
          ..addAll([for (final edge in end.edges) ...edge.arguments]);
      }
      var own = block.terminator is HirJump ? 0 : 1;
      if (block.terminator case HirInvoke(:final call)) own += _costOf(call);
      for (final instruction in block.instructions) {
        if (instruction case HirLoad(:final object) || HirStore(:final object)
            when exposesFields && hot && fields.containsKey(object)) {
          fields[object] = fields[object]! + 1;
        }
        if (instruction case HirLength(:final array)
            when exposesFields && hot && fields.containsKey(array)) {
          (lengths ??= {})[array] = (lengths[array] ?? 0) + 1;
        }
        if (hot) {
          escaping.addAll(switch (instruction) {
            HirLoad() => const [],
            HirStore(:final value) => [value],
            _ => instruction.inputs,
          });
        }
        own += _needsFrame(instruction) ? tooMuch : _costOf(instruction);
      }
      // What leads to throws is not worth calls, and takes only space.
      size += hot ? own : (own + 2) ~/ 3;
    }
    final made = results.length == 1 ? results.single : null;
    late final constructs = made != null && _hasOnlyForwardEdges(function);
    final tested = _testedValues(function);
    final testedFields = {
      for (final op in tested.whereType<HirLoad>()) op.object,
    };
    final parameters = function.entry.parameters.indexed;
    return (
      size: size,
      hasCalls: callsOf(function).isNotEmpty,
      callsWhenHot: callsWhenHot,
      tested: [
        for (final (i, p) in parameters)
          if (tested.contains(p)) i,
      ],
      // Each length of an array made at the call site folds to its input.
      lengths: lengths == null
          ? const []
          : [
              for (final (i, p) in parameters)
                if (lengths[p] case final count? when size - count <= _small) i,
            ],
      made: made,
      // Whether the body may return at all, or only throws.
      returns: !cold.contains(function.entry),
      // Field access and allocation disappear for a local object. A test of
      // its field also has the same budget as a test of a direct argument.
      fields: [
        for (final (i, p) in parameters)
          if (fields[p]! > 0 &&
              !escaping.contains(p) &&
              size - fields[p]! - _allocationCost <=
                  (constructs || testedFields.contains(p) ? _simpler : _small))
            i,
      ],
    );
  }

  /// A factory with only forward edges visits each block at most once.
  static bool _hasOnlyForwardEdges(HirFunction function) {
    final seen = <HirBlock>{};
    for (final block in function.blocks) {
      seen.add(block);
      if (block.terminator!.edges.any((e) => seen.contains(e.target))) {
        return false;
      }
    }
    return true;
  }

  /// The values of [function] whose values or classes it branches on.
  Set<HirValue> _testedValues(HirFunction function) {
    final tested = <HirValue>{};
    for (final block in function.blocks) {
      for (final instruction in block.instructions) {
        switch (instruction) {
          case HirIsInstance() || HirHasClass():
            tested.add(instruction.inputs.first);
          // Knowing the class gains nothing where only one function is called.
          case HirVirtualCall(:final selector, :final inputs)
              when !_onlyTargets.containsKey(selector):
            tested.add(inputs.first);
          case HirCall(:final HirFunction target, :final arguments):
            final shape = _shapeOf(target);
            if (shape.size > _simpler) continue;
            tested.addAll(shape.tested.map((i) => arguments[i]));
          default:
            break;
        }
      }
      if (block.terminator case HirBranch(:final condition)) {
        tested.add(condition);
      }
    }
    return tested;
  }

  static const _allocationCost = 2;

  static int _costOf(HirInstruction instruction) => switch (instruction) {
    HirConst() || HirNull() || HirStatic() || HirClassNumber() => 0,
    HirRefine() => 0,
    HirCall(:final arguments) => 1 + arguments.length ~/ 2,
    HirVirtualCall() => 3,
    HirNew() || HirNewArray() || HirBox() => _allocationCost,
    _ => 1,
  };

  /// Whether [instruction] depends on the frame that it is done in.
  static bool _needsFrame(HirInstruction instruction) => switch (instruction) {
    HirMachine(:final op) =>
      op == .frameAddress ||
          op == .resume ||
          op == .trap ||
          op == .callNative ||
          op == .callBlock ||
          op == .nativeFrame,
    _ => false,
  };
}

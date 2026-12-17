import 'package:dartc_compiler/hir.dart';

import 'calls.dart';
import 'flow_rewrite.dart';

/// An empty set has no non-null values. Null represents any class.
typedef _Classes = Set<HirClass>?;

/// Tracks reachable call targets through arguments, results, and Dart fields.
HirModule flowClasses(HirModule module) =>
    (_ClassFlow(module).._solve())._resolved();

/// Limit the next rewrite to live callers. Other bodies remain available
/// until dispatch has been resolved, including for speculative inlining.
({List<HirFunction> functions, Map<HirField, Set<HirClass>> fields}) classFacts(
  HirModule module,
) {
  final flow = _ClassFlow(module).._solve();
  return (
    functions: module.functions.where(flow._live.containsKey).toList(),
    fields: {
      for (final MapEntry(:key, :value) in flow._fields.entries)
        if (value._classes case final classes? when classes.isNotEmpty)
          key: classes,
    },
  );
}

/// Virtual call receivers are non-null. The facts track their possible classes.
final class _ClassFlow(final HirModule input) {
  final _live = <HirFunction, _Body>{};
  final _pending = <_Body>[];
  final _queue = <_Value>[];
  final _fields = <HirField, _Value>{};
  final _globals = <HirGlobal, _Value>{};
  final _constants = <HirConstObject>{};
  final _sites = <HirVirtualCall, List<_Site>>{};
  final _unknownCalls = <(HirSelector, HirTypeTest?), _UnknownCalls>{};

  void _root(HirFunction root) {
    final body = _body(root);
    for (final parameter in root.entry.parameters) {
      if (parameter.type == .reference) body.value(parameter).add(null);
    }
  }

  void _solve() {
    entryPoints(input).forEach(_root);
    for (final global in input.globals) {
      if (global.initial case final HirConstObject object) _constant(object);
    }
    input.sealedTypes.keys.forEach(_constant);
    while (_pending.isNotEmpty || _queue.isNotEmpty) {
      while (_pending.isNotEmpty) {
        _visit(_pending.removeLast());
      }
      while (_queue.isNotEmpty) {
        _queue.removeLast().publish();
      }
    }
  }

  HirModule _resolved() {
    final direct = <HirVirtualCall, HirFunction>{};
    final rewritten = <HirFunction>{};
    final rows = <HirSelector, Map<HirClass, HirFunction>>{};
    for (final MapEntry(key: call, value: sites) in _sites.entries) {
      if (sites.first.targets.singleOrNull case final target?
          when sites.every((site) => site.targets.singleOrNull == target)) {
        direct[call] = target;
        rewritten.addAll(sites.map((site) => site.function));
        continue;
      }
      final selector = call.selector, row = input.dispatch[selector]!;
      final selected = rows.putIfAbsent(selector, () => {});
      for (final site in sites) {
        for (final class_ in site.classes) {
          selected[class_] = row[class_]!;
        }
      }
    }
    for (final function in rewritten) {
      useDirectCalls(function, direct);
    }
    return input.retainReachable(_live.containsKey, {
      for (final key in input.dispatch.keys) key: ?rows[key],
    });
  }

  _Body _body(HirFunction function) => _live.putIfAbsent(function, () {
    final body = _Body(function, _queue);
    _pending.add(body);
    return body;
  });

  _Value _field(HirField field) =>
      _fields.putIfAbsent(field, () => _Value(_queue));

  /// What a global holds: its first value and what code stores.
  _Value _global(HirGlobal global) => _globals.putIfAbsent(global, () {
    final value = _Value(_queue);
    if (global.initial case final HirConstObject object) {
      value.addClass(object.target);
    }
    return value;
  });

  static bool _tracks(HirField field) =>
      field.type == .reference && field.hasKnownStores && !field.isWeak;

  void _constant(HirConstObject object) {
    final pending = [object];
    while (pending.isNotEmpty) {
      final object = pending.removeLast();
      if (!_constants.add(object)) continue;
      for (final MapEntry(:key, :value) in object.fields.entries) {
        if (value is! HirConstObject) continue;
        pending.add(value);
        if (_tracks(key)) _field(key).addClass(value.target);
      }
      if (object.target.elements == .references) {
        pending.addAll(
          object.elements?.whereType<HirConstObject>() ?? const [],
        );
      }
    }
  }

  void _visit(_Body body) {
    for (final block in body.function.blocks) {
      for (final instruction in block.instructions) {
        _instruction(body, instruction);
      }
      final end = block.terminator!;
      if (end case HirInvoke(:final call)) _instruction(body, call);
      if (end case HirReturn(:final value?) when value.type == .reference) {
        body.value(value).copyInto(body.result);
      }
      for (final edge in end.edges) {
        _edge(body, end, edge);
      }
    }
  }

  void _edge(_Body body, HirTerminator end, HirEdge edge) {
    final implicit = end.implicit(edge).length;
    for (final (i, parameter) in edge.target.parameters.indexed) {
      if (parameter.type != .reference) continue;
      final output = body.value(parameter);
      final origin = i >= implicit
          ? edge.arguments[i - implicit]
          : end is HirInvoke && edge == end.onReturn
          ? end.call
          : null;
      if (origin == null) {
        output.add(null);
      } else {
        body.value(origin).copyInto(output);
      }
    }
  }

  void _instruction(_Body body, HirInstruction instruction) {
    switch (instruction) {
      case HirVirtualCall():
        _virtual(body, instruction);
      case HirCall(target: final HirFunction target):
        _call(body, instruction, target, virtual: false);
      case HirCall(target: HirLeafFunction(:final calls)):
        calls.forEach(_root);
        if (instruction.type == .reference) body.value(instruction).add(null);
      case HirNew(:final target) ||
          HirNewArray(:final target) ||
          HirBox(:final target):
        body.value(instruction).addClass(target);
      case HirStatic(:final object):
        _constant(object);
        body.value(instruction).addClass(object.target);
      case HirRefine(:final value, :final classes):
        final output = body.value(instruction);
        body.value(value).watch((facts) {
          output.add(facts?.intersection(classes) ?? classes);
        });
      case HirStore(:final field, :final value) when _tracks(field):
        final slot = _field(field);
        body.value(value).watch((classes) {
          // Isolate serialization may replace external typed storage with
          // an ordinary typed list, then place it in this field on decoding.
          slot.add(
            classes?.any((class_) => class_.isOutsideTypedData) == true
                ? null
                : classes,
          );
        });
      case HirLoad(:final field) when _tracks(field):
        _field(field).copyInto(body.value(instruction));
      case HirStoreGlobal(:final global, :final value)
          when global.type == .reference:
        body.value(value).copyInto(_global(global));
      case HirLoadGlobal(:final global) when global.type == .reference:
        _global(global).copyInto(body.value(instruction));
      case HirNull():
        break;
      case _ when instruction.type == .reference:
        body.value(instruction).add(null);
      default:
        break;
    }
  }

  _Body _call(
    _Body caller,
    HirCalling call,
    HirFunction target, {
    required bool virtual,
  }) {
    final callee = _body(target);
    for (final (i, argument) in call.inputs.indexed.skip(virtual ? 1 : 0)) {
      if (argument.type != .reference) continue;
      final parameter = target.entry.parameters[i];
      caller.value(argument).copyInto(callee.value(parameter));
    }
    if (call.type == .reference) {
      callee.result.copyInto(caller.value(call));
    }
    return callee;
  }

  void _virtual(_Body body, HirVirtualCall call) {
    final HirVirtualCall(:selector, :receiver, :bound) = call;
    final row = input.dispatch[selector]!;
    final site = _Site(body.function);
    (_sites[call] ??= []).add(site);
    final bounds = bound == null ? null : input.tests[bound]!;
    body.value(receiver).watch((facts) {
      if (facts == null) {
        final unknown = _unknownCalls.putIfAbsent((
          selector,
          bound,
        ), () => _connectUnknown(selector, row, bounds));
        site.unknown = unknown;
        for (final (i, argument) in call.arguments.indexed) {
          if (unknown.arguments[i] case final node?) {
            body.value(argument).copyInto(node);
          }
        }
        unknown.result?.copyInto(body.value(call));
        return;
      }
      for (final class_ in facts) {
        if (bounds != null && !bounds.contains(class_)) continue;
        final target = row[class_];
        if (target == null || !site.knownClasses.add(class_)) continue;
        final callee = site.knownTargets.add(target)
            ? _call(body, call, target, virtual: true)
            : _live[target]!;
        callee.value(target.entry.parameters.first).addClass(class_);
      }
    });
  }

  /// Calls with the same selector and receiver bound share sources and results
  /// when the receiver is unknown within that bound.
  _UnknownCalls _connectUnknown(
    HirSelector selector,
    Map<HirClass, HirFunction> row,
    Set<HirClass>? bounds,
  ) {
    final arguments = [
      for (final type in selector.parameters)
        if (type == .reference) _Value(_queue) else null,
    ];
    final result = selector.result == .reference ? _Value(_queue) : null;
    final classes = <HirClass>{};
    final targets = <HirFunction>{};
    for (final MapEntry(key: class_, value: target) in row.entries) {
      if (bounds != null && !bounds.contains(class_)) continue;
      classes.add(class_);
      final callee = _body(target);
      callee.value(target.entry.parameters.first).addClass(class_);
      if (!targets.add(target)) continue;
      for (final (i, arg) in arguments.indexed) {
        arg?.copyInto(callee.value(target.entry.parameters[i + 1]));
      }
      if (result != null) callee.result.copyInto(result);
    }
    return _UnknownCalls(arguments, result, classes, targets);
  }
}

final class _UnknownCalls(
  final List<_Value?> arguments,
  final _Value? result,
  final Set<HirClass> classes,
  final Set<HirFunction> targets,
);

final class _Body(final HirFunction function, final List<_Value> _queue) {
  final _values = <HirValue, _Value>{};
  late final result = _Value(_queue);

  _Value value(HirValue value) =>
      _values.putIfAbsent(value, () => _Value(_queue));
}

final class _Site(final HirFunction function) {
  final knownClasses = <HirClass>{};
  final knownTargets = <HirFunction>{};
  _UnknownCalls? unknown;
  Set<HirClass> get classes => unknown?.classes ?? knownClasses;
  Set<HirFunction> get targets => unknown?.targets ?? knownTargets;
}

final class _Value(final List<_Value> _queue) {
  _Classes _classes = const {};
  var _waiting = false;
  List<_Value>? _copies;
  List<void Function(_Classes)>? _uses;

  void addClass(HirClass class_) {
    final classes = _classes;
    if (classes == null) return;
    if (classes.isEmpty) {
      _classes = {class_};
    } else if (!classes.add(class_)) {
      return;
    }
    _schedule();
  }

  void add(_Classes incoming) {
    final classes = _classes;
    if (classes == null) return;
    if (incoming == null) {
      _classes = null;
    } else if (incoming.isEmpty) {
      return;
    } else if (classes.isEmpty) {
      _classes = Set.of(incoming);
    } else {
      final previous = classes.length;
      classes.addAll(incoming);
      if (previous == classes.length) return;
    }
    _schedule();
  }

  void _schedule() {
    if (!_waiting) {
      _waiting = true;
      _queue.add(this);
    }
  }

  void copyInto(_Value other) {
    if (this == other) return;
    if (_classes != null) (_copies ??= []).add(other);
    if (!_waiting || _classes == null) other.add(_classes);
  }

  void watch(void Function(_Classes) use) {
    if (_classes != null) (_uses ??= []).add(use);
    if (!_waiting || _classes == null) use(_classes);
  }

  void publish() {
    _waiting = false;
    final classes = _classes;
    for (final copy in _copies ?? const <_Value>[]) {
      copy.add(classes);
    }
    final uses = _uses;
    if (classes == null) {
      _copies = null;
      _uses = null;
    }
    if (uses == null) return;
    // Adding an argument edge may add another observation on this value.
    final snapshot = classes == null ? null : Set<HirClass>.of(classes);
    final count = uses.length;
    for (var i = 0; i < count; i++) {
      uses[i](snapshot);
    }
  }
}

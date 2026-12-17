import 'package:dartc_compiler/hir.dart';

import 'calls.dart';
import 'flow_rewrite.dart';

/// An empty set has no non-null values. Null represents any class.
typedef _Classes = Set<HirClass>?;

/// Tracks reachable call targets through arguments, results, and Dart fields.
HirModule flowClasses(HirModule module) =>
    (_ClassFlow(module).._solve())._resolved();

/// Virtual call receivers are non-null. The facts track their possible classes.
final class _ClassFlow(final HirModule input) {
  final _live = <HirFunction, _Body>{};
  final _pending = <_Body>[];
  final _queue = <_Value>[];
  final _fields = <HirField, _Value>{};
  final _globals = <HirGlobal, _Value>{};
  final _constants = <HirConstObject>{};
  final _singletons = <HirClass, Set<HirClass>>{};
  final _sites = <HirVirtualCall, List<_Site>>{};
  final _unknownCalls = <(HirSelector, HirTypeTest?), _UnknownCalls>{};

  Set<HirClass> _only(HirClass type) => _singletons[type] ??= {type};

  // Local names are needed only while connecting the current body. The
  // propagation graph uses values directly, even for deferred virtual calls.
  final _values = <HirValue, _Value>{};
  _Value _value(HirValue value) => _values[value] ??= _Value(_queue);

  void _root(HirFunction root) {
    for (final parameter in _body(root).parameters) {
      parameter?.add(null);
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
      value.add(_only(object.target));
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
        if (_tracks(key)) _field(key).add(_only(value.target));
      }
      if (object.target.elements == .references) {
        pending.addAll(
          object.elements?.whereType<HirConstObject>() ?? const [],
        );
      }
    }
  }

  void _visit(_Body body) {
    final parameters = body.function.entry.parameters;
    for (var i = 0; i < parameters.length; i++) {
      if (body.parameters[i] case final value?) _values[parameters[i]] = value;
    }
    for (final block in body.function.blocks) {
      for (final instruction in block.instructions) {
        _instruction(body.function, instruction);
      }
      final end = block.terminator!;
      if (end case HirInvoke(:final call)) _instruction(body.function, call);
      if (end case HirReturn(:final value?) when value.type == .reference) {
        _value(value).copyInto(body.result);
      }
      for (final edge in end.edges) {
        _edge(end, edge);
      }
    }
    _values.clear();
  }

  void _edge(HirTerminator end, HirEdge edge) {
    final implicit = end.implicit(edge).length;
    for (final (i, parameter) in edge.target.parameters.indexed) {
      if (parameter.type != .reference) continue;
      final output = _value(parameter);
      final origin = i >= implicit
          ? edge.arguments[i - implicit]
          : end is HirInvoke && edge == end.onReturn
          ? end.call
          : null;
      if (origin == null) {
        output.add(null);
      } else {
        _value(origin).copyInto(output);
      }
    }
  }

  void _instruction(HirFunction function, HirInstruction instruction) {
    switch (instruction) {
      case HirVirtualCall():
        _virtual(function, instruction);
      case HirCall(target: final HirFunction target, :final arguments):
        final callee = _body(target);
        for (var i = 0; i < arguments.length; i++) {
          if (callee.parameters[i] case final input?) {
            _value(arguments[i]).copyInto(input);
          }
        }
        if (instruction.type == .reference) {
          callee.result.copyInto(_value(instruction));
        }
      case HirCall(target: HirLeafFunction(:final calls)):
        calls.forEach(_root);
        if (instruction.type == .reference) _value(instruction).add(null);
      case HirNew(:final target) ||
          HirNewArray(:final target) ||
          HirBox(:final target):
        _value(instruction).add(_only(target));
      case HirStatic(:final object):
        _constant(object);
        _value(instruction).add(_only(object.target));
      case HirRefine(:final value, :final classes):
        final output = _value(instruction);
        _value(value).watch((facts) {
          output.add(facts?.intersection(classes) ?? classes);
        });
      case HirStore(:final field, :final value) when _tracks(field):
        final slot = _field(field);
        _value(value).watch((classes) {
          // Isolate serialization may replace external typed storage with
          // an ordinary typed list, then place it in this field on decoding.
          slot.add(
            classes?.any((class_) => class_.isOutsideTypedData) == true
                ? null
                : classes,
          );
        });
      case HirLoad(:final field) when _tracks(field):
        _field(field).copyInto(_value(instruction));
      case HirStoreGlobal(:final global, :final value)
          when global.type == .reference:
        _value(value).copyInto(_global(global));
      case HirLoadGlobal(:final global) when global.type == .reference:
        _global(global).copyInto(_value(instruction));
      case HirNull():
        break;
      case _ when instruction.type == .reference:
        _value(instruction).add(null);
      default:
        break;
    }
  }

  void _virtual(HirFunction function, HirVirtualCall call) {
    final arguments = [
      for (final argument in call.arguments)
        argument.type == .reference ? _value(argument) : null,
    ];
    final result = call.type == .reference ? _value(call) : null;
    final HirVirtualCall(:selector, :receiver, :bound) = call;
    final row = input.dispatch[selector]!;
    final site = _Site(function);
    (_sites[call] ??= []).add(site);
    final bounds = bound == null ? null : input.tests[bound]!;
    _value(receiver).watch((facts) {
      if (facts == null) {
        final unknown = _unknownCalls.putIfAbsent((
          selector,
          bound,
        ), () => _connectUnknown(selector, row, bounds));
        site.unknown = unknown;
        for (var i = 0; i < arguments.length; i++) {
          arguments[i]?.copyInto(unknown.arguments[i]!);
        }
        unknown.result?.copyInto(result!);
        return;
      }
      for (final class_ in facts) {
        if (bounds != null && !bounds.contains(class_)) continue;
        final target = row[class_];
        if (target == null || !site.knownClasses.add(class_)) continue;
        final callee = _body(target);
        if (site.knownTargets.add(target)) callee.receive(arguments, result);
        callee.parameters.first!.add(_only(class_));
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
      callee.parameters.first!.add(_only(class_));
      if (targets.add(target)) callee.receive(arguments, result);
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
  final parameters = [
    for (final type in function.parameters)
      type == .reference ? _Value(_queue) : null,
  ];
  late final result = _Value(_queue);

  /// The receiver has its own, class-specific source.
  void receive(List<_Value?> arguments, _Value? output) {
    for (var i = 0; i < arguments.length; i++) {
      arguments[i]?.copyInto(parameters[i + 1]!);
    }
    if (output != null) result.copyInto(output);
  }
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

  // Copies and observers borrow a stable set. A later union only needs
  // private storage if it actually adds a class.
  bool _shared = false;
  _Classes get _snapshot {
    _shared = true;
    return _classes;
  }

  void add(_Classes incoming) {
    final classes = _classes;
    if (classes == null || identical(classes, incoming)) return;
    if (incoming == null) {
      _classes = null;
    } else if (incoming.isEmpty) {
      return;
    } else if (classes.isEmpty) {
      _classes = incoming;
      _shared = true;
    } else if (_shared) {
      if (classes.containsAll(incoming)) return;
      _classes = {...classes, ...incoming};
      _shared = false;
    } else {
      final previous = classes.length;
      classes.addAll(incoming);
      if (previous == classes.length) return;
    }
    if (!_waiting) {
      _waiting = true;
      _queue.add(this);
    }
  }

  void copyInto(_Value other) {
    if (this == other) return;
    if (_classes != null) (_copies ??= []).add(other);
    if (!_waiting || _classes == null) other.add(_snapshot);
  }

  void watch(void Function(_Classes) use) {
    if (_classes != null) (_uses ??= []).add(use);
    if (!_waiting || _classes == null) use(_snapshot);
  }

  void publish() {
    _waiting = false;
    final classes = _snapshot;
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
    final count = uses.length;
    for (var i = 0; i < count; i++) {
      uses[i](classes);
    }
  }
}

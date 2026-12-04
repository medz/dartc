import 'package:dartc_compiler/hir.dart';

import 'calls.dart' show entryPoints;

typedef _Incoming = (HirFunction, HirCalling);
typedef _Query = (Object, HirFunction?);
typedef _Allocation = (HirBlock, int);

final class _Pending(final _Query key, final Iterator<_Query> inputs) {
  Object? value;
  _Query? child;
}

typedef LiteralFacts = ({
  Map<HirVirtualCall, Object> calls,
  Map<HirFunction, Map<HirParameter, bool>> booleans,
});

/// Proves literal inputs where they can simplify calls or branches.
LiteralFacts proveLiterals(
  HirModule module,
  Iterable<HirFunction> additionalRoots,
) {
  final proof = _LiteralProof(module, additionalRoots);
  return (
    calls: module.hasStringOperations ? proof.foldStrings() : const {},
    booleans: proof.entryBooleans(),
  );
}

final class _LiteralProof(
  final HirModule module,
  final Iterable<HirFunction> _additionalRoots,
) {
  final _folded = <HirVirtualCall, Object>{};
  final _facts = <_Query, Object?>{};
  final _incoming = <HirFunction, List<_Incoming>>{};
  final _ambiguous = <HirFunction>{};
  final _ambiguousCalls = <(HirSelector, HirTypeTest?)>{};
  final _bounds = <(HirSelector, HirTypeTest?), List<HirFunction>>{};
  final _phis = <HirFunction, Map<HirParameter, List<HirValue?>>>{};
  final _writes = <HirField, List<_Query>>{};
  final _constructors = <HirFunction, Set<HirField>>{};
  final _initializedByBlock = <HirBlock, Map<int, Set<HirField>>>{};
  late final _entries = {...entryPoints(module), ..._additionalRoots};
  late final _functions = module.functions.toSet();
  late final _classesByField = {
    for (final c in module.classes)
      for (final field in c.ownFields) field: c,
  };
  late final _instances = _indexInstances();
  late final _children = _indexChildren();
  var _built = false;

  static HirConstObject? _literal(HirValue value) {
    while (value is HirRefine) {
      value = value.value;
    }
    return value is HirStatic ? value.object : null;
  }

  static bool _lowerIdentity(String text) => text.codeUnits.every(
    (unit) => unit < 0x80 && (unit < 0x41 || unit > 0x5A),
  );

  Map<HirVirtualCall, Object> foldStrings() {
    for (final (owner, call, work) in _candidates()) {
      final found = _literal(call.receiver);
      if (work == HirStringOperation.lowerCase) {
        final text = _text(found);
        if (found != null && text != null && _lowerIdentity(text)) {
          _folded[call] = found;
        }
        continue;
      }
      final suffix = _text(_literal(call.arguments.single));
      if (suffix == null) continue;
      final receiver = found ?? _prove((call.receiver, owner));
      final text = _text(receiver);
      if (text != null) _folded[call] = text.endsWith(suffix);
    }
    return _folded;
  }

  /// Finds known entry parameters that a function branches on.
  Map<HirFunction, Map<HirParameter, bool>> entryBooleans() {
    final found = <HirFunction, Map<HirParameter, bool>>{};
    for (final function in module.functions) {
      if (!function.parameters.contains(HirType.boolean) ||
          _entries.contains(function)) {
        continue;
      }
      final parameters = function.entry.parameters;
      for (final block in function.blocks) {
        if (block.terminator case HirBranch(condition: final HirParameter value)
            when parameters.contains(value)) {
          if (_prove((value, function)) case final bool literal) {
            (found[function] ??= {})[value] = literal;
          }
        }
      }
    }
    return found;
  }

  /// Visits calls still present after translation has split coroutines.
  Iterable<(HirFunction, HirVirtualCall, HirStringOperation)>
  _candidates() sync* {
    for (final function in module.functions) {
      for (final block in function.blocks) {
        for (final instruction in block.instructions) {
          if (instruction case HirVirtualCall(:final stringOperation?)) {
            yield (function, instruction, stringOperation);
          }
        }
        if (block.terminator case HirInvoke(call: final HirVirtualCall call)) {
          if (call.stringOperation case final operation?) {
            yield (function, call, operation);
          }
        }
      }
    }
  }

  static String? _text(Object? value) {
    if (value is! HirConstObject) return null;
    final bytes = value.elements?.cast<int>();
    if (bytes == null) return null;
    return switch (value.target.stringEncoding) {
      .latin1 => String.fromCharCodes(bytes),
      .utf16 => String.fromCharCodes([
        for (var i = 0; i < bytes.length; i += 2) bytes[i] | bytes[i + 1] << 8,
      ]),
      null => null,
    };
  }

  List<HirFunction> _possible(HirVirtualCall call) =>
      _bounds.putIfAbsent((call.selector, call.bound), () {
        final row = module.dispatch[call.selector]!;
        final bound = call.bound;
        if (bound == null) return row.values.toSet().toList();
        final possible = module.tests[bound]!;
        final classes = possible.length < row.length
            ? possible
            : row.keys.where(possible.contains);
        return {for (final c in classes) ?row[c]}.toList();
      });

  HirFunction? _target(HirCalling call) => switch (call) {
    HirCall(target: final HirFunction target) => target,
    HirVirtualCall() => _possible(call).singleOrNull,
    _ => null,
  };

  void _indexCall(HirFunction owner, HirCalling call) {
    if (_target(call) case final target?) {
      (_incoming[target] ??= []).add((owner, call));
    } else if (call case HirVirtualCall(:final selector, :final bound)
        when _ambiguousCalls.add((selector, bound))) {
      _ambiguous.addAll(_possible(call));
    }
  }

  void _index() {
    if (_built) return;
    _built = true;
    for (final function in module.functions) {
      for (final block in function.blocks) {
        for (final instruction in block.instructions) {
          if (instruction is HirCalling) _indexCall(function, instruction);
          if (instruction case HirStore(:final field, :final value)
              when field.hasKnownStores && !field.isWeak) {
            (_writes[field] ??= []).add((value, function));
          }
        }
        if (block.terminator case HirInvoke(:final call)) {
          _indexCall(function, call);
        }
      }
    }
  }

  /// A pending dependency is unknown if encountered again before it finishes.
  Object? _prove(_Query query) {
    final pending = <_Pending>[];
    void visit(_Query input) {
      final (subject, _) = input;
      if (_facts.containsKey(input)) return;
      if (subject case HirStatic(:final object)) {
        _facts[input] = object;
      } else if (subject case HirConst(value: final bool value)) {
        _facts[input] = value;
      } else {
        _facts[input] = null;
        pending.add(_Pending(input, _sources(input).iterator));
      }
    }

    visit(query);
    while (pending.isNotEmpty) {
      final frame = pending.last;
      if (frame.child case final child?) {
        final found = _facts[child];
        if (found == null ||
            frame.value != null && !identical(frame.value, found)) {
          pending.removeLast();
          continue;
        }
        frame.value = found;
      }
      if (frame.inputs.moveNext()) {
        final input = frame.inputs.current;
        frame.child = input;
        visit(input);
      } else {
        if (frame.value case final value?) {
          _facts[frame.key] = _finish(frame.key.$1, value);
        }
        pending.removeLast();
      }
    }
    return _facts[query];
  }

  Iterable<_Query> _sources(_Query query) {
    final (key, owner) = query;
    return switch (key) {
      HirRefine(:final value) => [(value, owner)],
      HirLoad(:final field) when field.hasKnownStores && !field.isWeak => [
        (field, null),
      ],
      HirParameter() => _parameter(owner!, key),
      HirVirtualCall(stringOperation: .lowerCase, :final receiver) => [
        (receiver, owner),
      ],
      HirCalling() => [if (_target(key) case final target?) (target, null)],
      HirFunction() when _functions.contains(key) => [
        for (final block in key.blocks)
          if (block.terminator case HirReturn(:final value?)) (value, key),
      ],
      HirField() => _fieldSources(key),
      _ => const [],
    };
  }

  Object? _finish(Object key, Object value) {
    if (key is HirField &&
        (value is! HirConstObject || !_agreesWithInstances(key, value))) {
      return null;
    }
    if (key case HirVirtualCall(stringOperation: .lowerCase)) {
      if (value is! HirConstObject) return null;
      final text = _text(value);
      if (text == null || !_lowerIdentity(text)) return null;
      _folded[key] = value;
    }
    return value;
  }

  Iterable<_Query> _parameter(HirFunction owner, HirParameter parameter) {
    final index = owner.entry.parameters.indexOf(parameter);
    if (index >= 0) {
      _index();
      if (_entries.contains(owner) || _ambiguous.contains(owner)) {
        return const [];
      }
      return [
        for (final (caller, call) in _incoming[owner] ?? const <_Incoming>[])
          (call.inputs[index], caller),
      ];
    }
    final values = _phis.putIfAbsent(owner, () => _indexPhis(owner))[parameter];
    if (values == null || values.contains(null)) return const [];
    return values.map((value) => (value!, owner));
  }

  Iterable<_Query> _fieldSources(HirField field) {
    _index();
    return _writes[field] ?? const [];
  }

  Map<HirParameter, List<HirValue?>> _indexPhis(HirFunction function) {
    final result = <HirParameter, List<HirValue?>>{};
    for (final block in function.blocks) {
      final end = block.terminator!;
      for (final edge in end.edges) {
        final implicit = end.implicit(edge).length;
        for (final (index, parameter) in edge.target.parameters.indexed) {
          final value = index >= implicit
              ? edge.arguments[index - implicit]
              : end is HirInvoke && edge == end.onReturn
              ? end.call
              : null;
          (result[parameter] ??= []).add(value);
        }
      }
    }
    return result;
  }

  bool _agreesWithInstances(HirField field, HirConstObject found) {
    final owner = _classesByField[field];
    if (owner == null) return false;
    final (:allocations, :constants) = _instances;
    final pending = [owner];
    while (pending.isNotEmpty) {
      final class_ = pending.removeLast();
      for (final location in allocations[class_] ?? const <_Allocation?>[]) {
        if (location == null || !_initialized(location).contains(field)) {
          return false;
        }
      }
      if (constants[class_]?.any((object) => object.fields[field] != found) ??
          false) {
        return false;
      }
      pending.addAll(_children[class_] ?? const []);
    }
    return true;
  }

  Map<HirClass, List<HirClass>> _indexChildren() {
    final children = <HirClass, List<HirClass>>{}, seen = <HirClass>{};
    for (final class_ in module.classes) {
      var child = class_;
      while (seen.add(child)) {
        final parent = child.superclass;
        if (parent == null) break;
        (children[parent] ??= []).add(child);
        child = parent;
      }
    }
    return children;
  }

  Set<HirField> _initialized(_Allocation location) {
    final (block, index) = location;
    return _initializedByBlock.putIfAbsent(
      block,
      () => _initializations(block),
    )[index]!;
  }

  /// Stores to each fresh object before its first possible observation.
  Map<int, Set<HirField>> _initializations(HirBlock block) {
    final initialized = <int, Set<HirField>>{};
    final fresh = <HirValue, Set<HirField>>{};
    for (final (index, instruction) in block.instructions.indexed) {
      if (instruction is HirNew) {
        fresh[instruction] = initialized[index] = {};
        continue;
      }
      if (instruction case HirStore(:final field, :final object, :final value)
          when object != value) {
        if (fresh[object] case final fields?) {
          fields.add(field);
          fresh.remove(value);
          continue;
        }
      }
      if (instruction case HirCall(
        target: final HirFunction target,
        :final arguments,
      )) {
        final receiver = arguments.firstOrNull;
        if (fresh[receiver] case final fields?
            when !arguments.skip(1).contains(receiver)) {
          fields.addAll(
            _constructors.putIfAbsent(target, () => _prefix(target)),
          );
        }
      }
      for (final input in instruction.inputs) {
        fresh.remove(input);
      }
    }
    return initialized;
  }

  static Set<HirField> _prefix(HirFunction target) {
    final self = target.entry.parameters.first;
    final fields = <HirField>{};
    for (final instruction in target.entry.instructions) {
      if (instruction
          case HirStore(:final field, object: final object, :final value)
          when object == self && value != self) {
        fields.add(field);
      } else if (instruction.inputs.contains(self)) {
        break;
      }
    }
    return fields;
  }

  /// Instances only matter after a field's explicit writes all agree.
  ({
    Map<HirClass, List<_Allocation?>> allocations,
    Map<HirClass, List<HirConstObject>> constants,
  })
  _indexInstances() {
    final allocations = <HirClass, List<_Allocation?>>{};
    final roots = {
      ...module.sealedTypes.keys,
      for (final global in module.globals)
        if (global.initial case final HirConstObject object) object,
    };
    for (final function in module.functions) {
      for (final block in function.blocks) {
        for (final (index, instruction) in block.instructions.indexed) {
          switch (instruction) {
            case HirNew(:final target):
              (allocations[target] ??= []).add((block, index));
            case HirNewArray(:final target) || HirBox(:final target):
              (allocations[target] ??= []).add(null);
            case HirStatic(:final object):
              roots.add(object);
            default:
              break;
          }
        }
        if (block.terminator case HirInvoke(
          call: HirNew(:final target) ||
              HirNewArray(:final target) ||
              HirBox(:final target),
        )) {
          (allocations[target] ??= []).add(null);
        }
      }
    }
    return (allocations: allocations, constants: _constants(roots));
  }

  static Map<HirClass, List<HirConstObject>> _constants(
    Set<HirConstObject> roots,
  ) {
    final seen = <HirConstObject>{};
    final constants = <HirClass, List<HirConstObject>>{};
    final pending = roots.toList();
    while (pending.isNotEmpty) {
      final value = pending.removeLast();
      if (!seen.add(value)) continue;
      (constants[value.target] ??= []).add(value);
      pending.addAll(value.fields.values.whereType<HirConstObject>());
      if (value.target.elements == .references) {
        pending.addAll(value.elements?.whereType<HirConstObject>() ?? const []);
      }
    }
    return constants;
  }
}

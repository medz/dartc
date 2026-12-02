import 'package:dartc_compiler/hir.dart';

enum _Fact() {
  unknown,
  nil,
  nonNull,
}

/// The exact class returned by a call whose arguments decide which exits run.
final class ReturnClasses() {
  final _results = <HirFunction, Map<Object, Object>>{};
  final _active = <HirFunction>{};

  HirClass? of(HirFunction target, List<HirValue> arguments) {
    final result = _call(target, arguments, const {});
    return result is HirClass ? result : null;
  }

  void changed(HirFunction function) => _results.remove(function);

  Object _call(
    HirFunction target,
    List<HirValue> arguments,
    Map<HirValue, Object> outer,
  ) {
    final inputs = [for (final value in arguments) _fact(value, outer)];
    Object key = _Fact.unknown;
    for (final (i, value) in inputs.indexed) {
      if (value != _Fact.unknown) key = (key, i, value);
    }
    final results = _results[target] ??= {};
    if (results[key] case final result?) return result;
    if (!_active.add(target)) return _Fact.unknown;
    final bindings = Map<HirValue, Object>.fromIterables(
      target.entry.parameters,
      inputs,
    );
    final result = _returns(target.entry, bindings);
    _active.remove(target);
    return results[key] = result;
  }

  Object _returns(HirBlock entry, Map<HirValue, Object> bindings) {
    Object? result;
    final pending = [entry], visited = <HirBlock>{entry};
    void visit(HirBlock block) {
      if (visited.add(block)) pending.add(block);
    }

    while (pending.isNotEmpty) {
      final end = pending.removeLast().terminator!;
      if (end case HirReturn(value: final value?)) {
        final found = switch (value) {
          HirCall(target: final HirFunction target, :final arguments) => _call(
            target,
            arguments,
            bindings,
          ),
          _ => _fact(value, bindings),
        };
        if (found == _Fact.unknown || result != null && result != found) {
          return _Fact.unknown;
        }
        result = found;
      }
      if (end case HirBranch(:final condition, :final ifTrue, :final ifFalse)) {
        if (_fact(condition, bindings) case final bool taken) {
          visit((taken ? ifTrue : ifFalse).target);
          continue;
        }
      }
      for (final edge in end.edges) {
        visit(edge.target);
      }
    }
    return result ?? _Fact.unknown;
  }

  static Object _fact(HirValue value, Map<HirValue, Object> bindings) =>
      switch (value) {
        HirParameter() => bindings[value] ?? _Fact.unknown,
        HirNull() => _Fact.nil,
        HirConst(value: final bool flag) => flag,
        HirConst() => _Fact.nonNull,
        HirNew(:final target) ||
        HirNewArray(:final target) ||
        HirBox(:final target) ||
        HirStatic(object: HirConstObject(:final target)) => target,
        HirCompare(:final relation, :final left, :final right)
            when relation.isEquality =>
          _equal(
            _fact(left, bindings),
            _fact(right, bindings),
            relation == .equal,
          ),
        _ => _Fact.unknown,
      };

  static Object _equal(Object left, Object right, bool equal) {
    if (left == _Fact.unknown || right == _Fact.unknown) return _Fact.unknown;
    if (left == _Fact.nil ||
        right == _Fact.nil ||
        left is bool && right is bool) {
      return (left == right) == equal;
    }
    return _Fact.unknown;
  }
}

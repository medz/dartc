part of '../dartc_frontend.dart';

/// A private Stopwatch measures a sum of disjoint running intervals.
/// Store the sum, the current interval's start and a running bit separately.
/// In particular a sample of zero is a valid time, even on restart.
extension on _Builder {
  bool _localWatch(VariableElement v, Expression init) {
    final type = v.type;
    if (type is! InterfaceType ||
        type.element.name != 'Stopwatch' ||
        !type.element.library.isDartCore ||
        !v.isFinal ||
        _cells.containsKey(v)) {
      return false;
    }
    final constructor = init is CascadeExpression ? init.target : init;
    if (constructor is! InstanceCreationExpression ||
        constructor.staticType != type ||
        !_directConstructor(constructor.constructorName) ||
        constructor.argumentList.arguments.isNotEmpty) {
      return false;
    }
    // Constructing a stopped watch reads no clock. A cascade can have a
    // visible start time, so it cannot be moved ahead of a late read.
    if (init is CascadeExpression && v.isLate) throw const _OutsideSlice();
    final area = _define(NewCells(3)), zero = _define(IntLiteral(0));
    _define(WriteCell(area, 0, zero));
    _define(WriteCell(area, 2, zero));
    (_watches ??= {})[v] = area;
    if (init is CascadeExpression) {
      for (final section in init.cascadeSections) {
        if (section is! MethodInvocation ||
            !section.isCascaded ||
            section.methodName.element?.library?.isDartCore != true ||
            section.argumentList.arguments.isNotEmpty) {
          throw const _OutsideSlice();
        }
        _controlWatch(area, section.methodName.name);
      }
    }
    return true;
  }

  ValueId _sampleTime() => _define(StaticCall(monotonicTime, []));

  ValueId _runningTime(ValueId area) {
    final previous = _define(ReadCell(area, 0));
    final start = _define(ReadCell(area, 1));
    final delta = _define(IntSubtract(_sampleTime(), start));
    return _define(IntAdd(previous, delta));
  }

  ValueId _controlWatch(ValueId area, String operation) {
    final running = _define(ReadCell(area, 2));
    final zero = _define(IntLiteral(0));
    switch (operation) {
      case 'start':
        return _choose(running, () => zero, () {
          _define(WriteCell(area, 1, _sampleTime()));
          _define(WriteCell(area, 2, _define(IntLiteral(1))));
          return zero;
        });
      case 'stop':
        return _choose(running, () {
          _define(WriteCell(area, 0, _runningTime(area)));
          _define(WriteCell(area, 2, zero));
          return zero;
        }, () => zero);
      case 'reset':
        _define(WriteCell(area, 0, zero));
        return _choose(running, () {
          _define(WriteCell(area, 1, _sampleTime()));
          return zero;
        }, () => zero);
      default:
        throw const _OutsideSlice();
    }
  }

  ValueId? _watchAccess(Expression node) {
    final (receiver, member) = switch (node) {
      PrefixedIdentifier(:final prefix, :final identifier) => (
        prefix,
        identifier,
      ),
      PropertyAccess(target: final SimpleIdentifier v, :final propertyName) => (
        v,
        propertyName,
      ),
      MethodInvocation(target: final SimpleIdentifier v, :final methodName)
          when !node.isCascaded &&
              !node.isNullAware &&
              node.argumentList.arguments.isEmpty =>
        (v, methodName),
      _ => (null, null),
    };
    if (receiver == null || member?.element?.library?.isDartCore != true) {
      return null;
    }
    final area = _watches![receiver.element];
    if (area == null) return null;
    final name = member!.name;
    if (node is MethodInvocation) return _controlWatch(area, name);
    if (name == 'frequency') return _define(IntLiteral(ticksPerSecond));
    final running = _define(ReadCell(area, 2));
    if (name == 'isRunning') return running;
    final ticks = _choose(
      running,
      () => _runningTime(area),
      () => _define(ReadCell(area, 0)),
    );
    return switch (name) {
      'elapsedTicks' => ticks,
      'elapsedMicroseconds' => _define(
        IntQuotient(ticks, _define(IntLiteral(1000))),
      ),
      'elapsedMilliseconds' => _define(
        IntQuotient(ticks, _define(IntLiteral(1000000))),
      ),
      _ => throw const _OutsideSlice(),
    };
  }

  /// Stdout is a blocking sink. Write an int through the same decimal
  /// formatter and partial-write handling as a line on standard output.
  ValueId? _stderrLine(MethodInvocation node) {
    if (node.methodName.name != 'writeln' ||
        node.isCascaded ||
        node.isNullAware ||
        node.methodName.element?.library?.uri.toString() != 'dart:io') {
      return null;
    }
    final target = node.target;
    final getter = switch (target) {
      SimpleIdentifier(:final element) => element,
      PrefixedIdentifier(:final identifier) => identifier.element,
      _ => null,
    };
    if (getter is! GetterElement ||
        getter.name != 'stderr' ||
        getter.enclosingElement is! LibraryElement ||
        getter.library.uri.toString() != 'dart:io' ||
        !_directBinding(target!)) {
      return null;
    }
    if (node.argumentList.arguments case [final Expression arg]
        when _kind(arg) == _Value.integer) {
      return _define(StaticCall(errorNumber, [_expression(arg)]));
    }
    throw const _OutsideSlice();
  }
}

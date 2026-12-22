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
        closures.captured.contains(v)) {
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
    final area = _define(NewCells(3)), zero = _literal(0);
    _define(WriteCell(area, 0, zero));
    _define(WriteCell(area, 2, zero));
    _bind(v, .of(_Value.watch, area));
    if (init is CascadeExpression) {
      for (final section in init.cascadeSections) {
        if (section is! MethodInvocation ||
            !section.isCascaded ||
            section.methodName.element?.library?.isDartCore != true ||
            section.argumentList.arguments.isNotEmpty) {
          throw const _OutsideSlice();
        }
        if (_controlWatch(area, section.methodName.name) == null) {
          throw const _OutsideSlice();
        }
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

  _Typed? _controlWatch(ValueId area, String operation) {
    final running = _define(ReadCell(area, 2));
    final zero = _literal(0);
    switch (operation) {
      case 'start':
        return _choose(running, () => _null, () {
          _define(WriteCell(area, 1, _sampleTime()));
          _define(WriteCell(area, 2, _literal(1)));
          return _null;
        });
      case 'stop':
        return _choose(running, () {
          _define(WriteCell(area, 0, _runningTime(area)));
          _define(WriteCell(area, 2, zero));
          return _null;
        }, () => _null);
      case 'reset':
        _define(WriteCell(area, 0, zero));
        return _choose(running, () {
          _define(WriteCell(area, 1, _sampleTime()));
          return _null;
        }, () => _null);
      default:
        return null;
    }
  }

  _Typed? _watched(ValueId area, String name) {
    if (name == 'frequency') return _number(ticksPerSecond);
    final running = _define(ReadCell(area, 2));
    if (name == 'isRunning') return _boolean(running);
    final divisor = switch (name) {
      'elapsedTicks' => 1,
      'elapsedMicroseconds' => 1000,
      'elapsedMilliseconds' => 1000000,
      _ => null,
    };
    if (divisor == null) return null;
    final ticks = _choose(
      running,
      () => _integer(_runningTime(area)),
      () => _integer(_define(ReadCell(area, 0))),
    );
    return divisor == 1
        ? ticks
        : _integer(_define(IntQuotient(ticks.word, _literal(divisor))));
  }

  /// Stdout is a blocking sink. Write an int through the same decimal
  /// formatter and partial-write handling as a line on standard output.
  _Typed? _stderrLine(MethodInvocation node) {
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
        !_directReceiver(target is PrefixedIdentifier ? target.prefix : null)) {
      return null;
    }
    final value = _arguments(node.argumentList).single.value;
    if (value.kind != _Value.integer) throw const _OutsideSlice();
    _define(StaticCall(errorNumber, [value.word]));
    return _null;
  }
}

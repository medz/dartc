import 'dart:math';
import 'dart:typed_data';

import 'block.dart';
import 'class.dart';
import 'global.dart';
import 'instruction.dart';
import 'module.dart';
import 'simulate.dart';
import 'value.dart';
import 'verify.dart';

/// Executes a program by the rules of Dart.
///
/// A program exceeding [maxSteps] is stopped with a [StateError].
final class HirInterpreter(
  final HirModule module, {
  final int maxSteps = 10000000,

  /// How many calls may be running before the stack overflows.
  final int maxDepth = 500,
}) {
  int _steps = 0, _depth = 0;
  late final _machine = HirMachineState(module);
  final _constants = <HirConstObject, HirObject>{};
  late final _globals = {
    for (final global in module.globals) global: _constant(global.initial),
  };

  /// Everything printed so far.
  String get output => _machine.output;

  /// Everything written to standard error so far.
  String get errors => _machine.errors;

  this {
    verifyHir(module);
  }

  /// The code of an exit that ended the program, or null if it returned.
  int? run() {
    try {
      _call(module.main, const []);
      return null;
    } on _Exit catch (exit) {
      return exit.code;
    } on _Thrown catch (thrown) {
      final uncaught = module.uncaught ?? (throw StateError('Uncaught.'));
      _call(uncaught, [thrown.exception, thrown.trace]);
      return 255;
    }
  }

  void _step() {
    if (++_steps > maxSteps) throw StateError('Step limit reached.');
  }

  Object? _call(HirFunction function, List<Object> arguments) {
    if (module.stackOverflow case final overflow?
        when function.checksStack && function != overflow) {
      if (_depth >= maxDepth) return _call(overflow, const []);
    }
    _depth++;
    try {
      return _run(function, arguments);
    } finally {
      _depth--;
    }
  }

  Object? _run(HirFunction function, List<Object> arguments) {
    final values = <HirValue, Object>{};
    void bind(HirBlock block, List<Object> arguments) {
      for (final (i, parameter) in block.parameters.indexed) {
        values[parameter] = arguments[i];
      }
    }

    List<Object> inputsOf(HirInstruction instruction) => [
      for (final input in instruction.inputs) values[input]!,
    ];

    var block = function.entry;
    bind(block, arguments);
    while (true) {
      for (final instruction in block.instructions) {
        _step();
        final result = _evaluate(instruction, inputsOf(instruction));
        if (result != null) values[instruction] = result;
      }
      _step();
      final HirEdge edge;
      var implicit = const <Object>[];
      switch (block.terminator!) {
        case HirReturn(:final value):
          return value == null ? null : values[value];
        case HirExit(:final code):
          throw _Exit(values[code] as int);
        case HirThrow(:final exception, :final trace):
          throw _Thrown(values[exception]!, values[trace]!);
        case HirInvoke(:final call, :final onReturn, :final onThrow):
          (edge, implicit) = _invoke(call, inputsOf(call), onReturn, onThrow);
        case HirUnreachable():
          throw StateError('Unreachable code in ${function.name}.');
        case HirJump(edge: final next):
          edge = next;
        case HirBranch(:final condition, :final ifTrue, :final ifFalse):
          edge = values[condition] as bool ? ifTrue : ifFalse;
      }
      final arguments = [
        ...implicit,
        for (final value in edge.arguments) values[value]!,
      ];
      block = edge.target;
      bind(block, arguments);
    }
  }

  (HirEdge, List<Object>) _invoke(
    HirCalling call,
    List<Object> inputs,
    HirEdge onReturn,
    HirEdge onThrow,
  ) {
    try {
      final result = _evaluate(call, inputs);
      return (onReturn, [if (call.type != null) result!]);
    } on _Thrown catch (thrown) {
      return (onThrow, [thrown.exception, thrown.trace]);
    }
  }

  Object? _evaluate(HirInstruction instruction, List<Object> inputs) {
    switch (instruction) {
      case HirConst(:final value):
        return value;
      case HirIntBinary(:final operator):
        return _int(operator, inputs[0] as int, inputs[1] as int);
      case HirFloatBinary(:final operator):
        return _float(operator, inputs[0] as double, inputs[1] as double);
      case HirBoolBinary(:final operator):
        return _bool(operator, inputs[0] as bool, inputs[1] as bool);
      case HirUnary(:final operator):
        final operand = inputs.single;
        return switch (operator) {
          .negateInt => -(operand as int),
          .complement => ~(operand as int),
          .negateFloat => -(operand as double),
          .not => !(operand as bool),
          .intToFloat => (operand as int).toDouble(),
          .floatToInt =>
            (operand as double).isFinite
                ? operand.toInt()
                : throw StateError('$operand is not finite.'),
          .floatBits => (ByteData(
            8,
          )..setFloat64(0, operand as double)).getInt64(0),
          .bitsFloat => (ByteData(
            8,
          )..setInt64(0, operand as int)).getFloat64(0),
          .squareRoot => sqrt(operand as double),
        };
      case HirCompare(:final relation):
        return _compare(relation, inputs[0], inputs[1]);
      case HirNull():
        return hirNull;
      case HirStatic(:final object):
        return _constant(object);
      case HirLoadGlobal(:final global):
        return _globals[global];
      case HirStoreGlobal(:final global):
        _globals[global] = inputs.single;
        return null;
      case HirPacked(:final op):
        (int, int) words(Object value) {
          final object = value as HirObject, fields = object.target.fields;
          return (
            object.fields[fields[0]] as int,
            object.fields[fields[1]] as int,
          );
        }
        final output = inputs[0] as HirObject;
        final (lo, hi) = op.apply(words(inputs[1]), words(inputs[2]));
        output.checkWritable();
        output.fields[output.target.fields[0]] = lo;
        output.fields[output.target.fields[1]] = hi;
        return null;
      case HirMachine(:final op):
        return _machine.run(op, inputs);
      case HirIsInstance(:final test):
        return module.tests[test]!.contains(_classOf(inputs.single));
      case HirHasClass(:final target):
        return _classOf(inputs.single) == target;
      case HirRefine(:final classes):
        return classes.contains(_classOf(inputs.single))
            ? inputs.single
            : throw StateError('${inputs.single} is of another class.');
      case HirNew(:final target):
        return HirObject(target);
      case HirBox(:final target):
        return HirObject(target)..fields[target.fields.single] = inputs.single;
      case HirNewArray(:final target):
        return HirObject(target, length: inputs.single as int);
      case HirLength():
        return _array(inputs.single).length;
      case HirLoadElement(:final element):
        return _array(inputs[0]).load(element, inputs[1] as int);
      case HirStoreElement(:final element):
        _array(inputs[0]).store(element, inputs[1] as int, inputs[2]);
        return null;
      case HirNativeFunction(:final name):
        throw UnsupportedError('The C function $name.');
      case HirClassNumber(:final target):
        return module.classes.indexOf(target);
      case HirLoad(:final field) || HirUnbox(:final field):
        return _load(field, inputs.single);
      case HirStore(:final field):
        _store(field, inputs[0], inputs[1]);
        return null;
      case HirVirtualCall():
        return _callVirtual(instruction, inputs);
      case HirCall(:final target):
        return _call(target as HirFunction, inputs);
    }
  }

  static bool _bool(HirBoolOperator operator, bool left, bool right) =>
      switch (operator) {
        .and => left & right,
        .or => left | right,
        .xor => left ^ right,
      };

  Object _load(HirField field, Object object) =>
      _object(object, field).fields[field] ??
      (throw StateError('${field.name} is not set.'));

  void _store(HirField field, Object given, Object value) {
    final object = _object(given, field);
    object.checkWritable();
    object.fields[field] = value;
  }

  Object? _callVirtual(HirVirtualCall call, List<Object> inputs) {
    final HirVirtualCall(:selector, :bound) = call;
    if (bound != null && !_passes(bound, inputs[0])) {
      throw StateError('${inputs[0]} is no ${bound.name}.');
    }
    return _call(_implementation(selector, inputs[0]), inputs);
  }

  bool _passes(HirTypeTest test, Object object) =>
      object is HirObject && module.tests[test]!.contains(object.target);

  Object _constant(Object? value) {
    if (value == null) return hirNull;
    if (value is! HirConstObject) return value;
    return _constants.putIfAbsent(value, () {
      final elements = value.elements;
      final object = HirObject(value.target, length: elements?.length);
      value.fields.forEach((field, content) {
        object.fields[field] = _constant(content);
      });
      for (final (i, element) in (elements ?? const []).indexed) {
        final isByte = value.target.elements == .bytes;
        object.store(isByte ? .uint8 : .reference, i, _constant(element));
      }
      object.isConstant = true;
      return object;
    });
  }

  /// The object [value], which must have [field].
  HirObject _object(Object value, HirField field) {
    if (value is HirObject && value.target.fields.contains(field)) return value;
    throw StateError('No field ${field.name} in $value.');
  }

  /// The class of [value], which must be an object.
  HirClass _classOf(Object value) => value is HirObject
      ? value.target
      : throw StateError('$value has no class.');

  /// The array [value].
  HirObject _array(Object value) =>
      value is HirObject && value.target.elements != null
      ? value
      : throw StateError('$value is no array.');

  HirFunction _implementation(HirSelector selector, Object receiver) {
    final function = receiver is HirObject
        ? module.dispatch[selector]![receiver.target]
        : null;
    return function ?? (throw StateError('No ${selector.name} in $receiver.'));
  }

  int _int(HirIntOperator operator, int left, int right) {
    if (operator.isDivision && right == 0 || operator.isShift && right < 0) {
      throw StateError('$left ${operator.symbol} $right is impossible.');
    }
    return switch (operator) {
      .add => left + right,
      .subtract => left - right,
      .multiply => left * right,
      .divide => left ~/ right,
      .modulo => left % right,
      .and => left & right,
      .or => left | right,
      .xor => left ^ right,
      .shiftLeft => left << right,
      .shiftRight => left >> right,
      .shiftRightUnsigned => left >>> right,
    };
  }

  double _float(HirFloatOperator operator, double left, double right) =>
      switch (operator) {
        .add => left + right,
        .subtract => left - right,
        .multiply => left * right,
        .divide => left / right,
        .modulo => left % right,
      };

  bool _compare(HirRelation relation, Object left, Object right) {
    if (relation == .equal) return left == right;
    if (relation == .notEqual) return left != right;
    final a = left as num, b = right as num;
    return switch (relation) {
      .less => a < b,
      .lessOrEqual => a <= b,
      .greater => a > b,
      _ => a >= b,
    };
  }
}

final class _Thrown(final Object exception, final Object trace)
    implements Exception;

final class _Exit(final int code) implements Exception;

import 'package:dartc_compiler/hir.dart';

import 'facts.dart';
import 'reduce.dart';

/// Where code is added, and what is known there.
typedef Place = ({HirBlock block, Scope scope, Memory memory});

/// Adds the code of a function, without what is not needed.
final class Emitter(
  final HirModule _module,
  final Map<HirVirtualCall, Object> _literalCalls, [

  /// The classes of what fields hold, where the whole program tells them.
  final Map<HirField, Set<HirClass>> _fieldClasses = const {},
]) {
  late final _emit = add;

  /// Where code is added, or null where it never comes.
  Place? place;

  bool get isReachable => place != null;

  /// The result of a core String call proved from literals in the program.
  HirValue? literalResult(HirVirtualCall call) => switch (_literalCalls[call]) {
    HirConstObject object => add(HirStatic(object)),
    bool value => add(HirConst(value)),
    _ => null,
  };

  /// Adds [instruction], unless its value is known.
  HirValue add(HirInstruction instruction) {
    final Place(:block, :scope, :memory) = place!;
    final key = keyOf(instruction);
    final known = key != null
        ? scope[key]
        : switch (instruction) {
            HirLoad(:final field, :final object) => memory.field(field, object),
            HirLoadGlobal(:final global) => memory.global(global),
            _ => null,
          };
    if (known != null) return known;
    if (instruction case HirRefine(:final value, :final classes)
        when _isKnownAs(value, classes)) {
      return value;
    }
    if (_answer(instruction) case final answer?) {
      return block.add(HirConst(answer));
    }
    final reduced = reduce(instruction, _emit);
    if (!identical(reduced, instruction)) return reduced;
    block.add(instruction);
    if (key != null) scope[key] = instruction;
    switch (instruction) {
      case HirLoad(:final field, :final object):
        memory.readField(field, object, instruction);
      case HirStore(:final field, :final object, :final value):
        if (field.isFinal) {
          scope[keyOf(HirLoad(field, object))!] = value;
        } else {
          memory.setField(field, object, value);
        }
      case HirLoadGlobal(:final global):
        memory.setGlobal(global, instruction);
      case HirStoreGlobal(:final global, :final value):
        memory.setGlobal(global, value);
      case HirCall() || HirVirtualCall():
        memory.clear();
      case HirMachine(:final op) when op != .classNumber:
        memory.clear();
      case HirUnbox(:final object):
        scope[unboxingOf(object)] = instruction;
      default:
        break;
    }
    return instruction;
  }

  /// Whether [test] already has an answer, without emitting a guard.
  bool? holds(HirHasClass test) =>
      _answer(test) ??
      switch (place!.scope[keyOf(test)!]) {
        HirConst(value: final bool value) => value,
        _ => null,
      };

  /// What [instruction] asks about the program or the class of an object.
  bool? _answer(HirInstruction instruction) {
    final Set<HirClass> passing;
    switch (instruction) {
      case HirMachine(op: .canReceiveNativeMessages):
        return _module.hasNativeMessageEntry;
      case HirMachine(op: .pollsImmediateKill):
        return _module.handleImmediateKill != null;
      case HirIsInstance(:final test):
        passing = _module.tests[test]!;
      case HirHasClass(:final target):
        passing = {target};
      default:
        return null;
    }
    final classes = classesOf(instruction.inputs.single);
    if (classes == null) return null;
    if (classes.every(passing.contains)) return true;
    return classes.any(passing.contains) ? null : false;
  }

  /// Whether how [value] is made tells that it is of [classes], and not null.
  ///
  /// What is known here only is not enough: it is forgotten when the function
  /// is made anew.
  static bool _isKnownAs(HirValue value, Set<HirClass> classes) =>
      isObject(value) && classesOfMade(value)!.every(classes.contains);

  /// What [call] of the runtime's test of types gives, if the type or the
  /// class of the object decides it, or null for a cast that it passes.
  ///
  /// Where the type is a sealed type of the module, no class is of it but
  /// those that pass its test, so classes that are known tell both ways.
  HirValue? answerOf(HirCall call) {
    if (call
        case HirCall(
          :final target,
          arguments: [final object, HirStatic(object: final type), ...],
        )
        when target == _module.isInstance || target == _module.castTo) {
      if (_module.topTypes.contains(type)) {
        return add(target == _module.castTo ? HirNull() : HirConst(true));
      }
      final test = _module.sealedTypes[type];
      if (test == null) return null;
      final classes = classesOf(object);
      if (classes == null || !isObject(object) && _unboxedAs(object) == null) {
        return null;
      }
      final passing = _module.tests[test]!;
      final passes = classes.every(passing.contains);
      if (target == _module.castTo) return passes ? add(HirNull()) : null;
      if (passes) return add(HirConst(true));
      if (!classes.any(passing.contains)) return add(HirConst(false));
    }
    return null;
  }

  /// The classes of boxes that [object] is one of, if it is unboxed where code
  /// is: elsewhere code never comes. It is then not null either.
  Set<HirClass>? _unboxedAs(HirValue object, [Scope? scope]) {
    if ((scope ?? place!.scope)[unboxingOf(object)] case HirUnbox(
      :final field,
    )) {
      return _module.boxes[field];
    }
    return null;
  }

  /// The classes that [value] can be of unless it is null, if they are known
  /// in [scope], or where code is.
  Set<HirClass>? classesOf(HirValue value, [Scope? scope]) {
    scope ??= place!.scope;
    final known =
            scope.classesOf(value) ??
            (value is HirLoad ? _fieldClasses[value.field] : null),
        boxes = _unboxedAs(value, scope);
    if (boxes == null || known == null) return known ?? boxes;
    return known.every(boxes.contains) ? known : known.intersection(boxes);
  }

  /// Whether only what fields hold in the whole program tells the classes of
  /// [value].
  bool knowsOnlyFromFields(HirValue value) =>
      value is HirLoad &&
      place!.scope.classesOf(value) == null &&
      _unboxedAs(value, place!.scope) == null &&
      _fieldClasses.containsKey(value.field);

  /// What is known in [block], which is after [scope], if it is because
  /// [condition] [holds] or not.
  Scope scopeAfter(
    Scope scope,
    HirBlock block,
    HirValue? condition, {
    required bool holds,
  }) {
    final inner = Scope(scope);
    if (condition is! HirInstruction) return inner;
    _assume(inner, condition, holds: holds);
    if (keyOf(condition) case final key?) {
      inner[key] = block.add(HirConst(holds));
    }
    if (condition is HirCompare) {
      for (final (implied, value) in impliedBy(condition, holds: holds)) {
        inner[keyOf(implied)!] = block.add(HirConst(value));
      }
    }
    return inner;
  }

  /// Says in [scope] what it means that [condition], on which code depends,
  /// [holds].
  void _assume(Scope scope, HirValue condition, {required bool holds}) {
    final Set<HirClass> passing;
    switch (condition) {
      case HirIsInstance(:final test):
        passing = _module.tests[test]!;
      case HirHasClass(:final target):
        passing = {target};
      default:
        return;
    }
    final object = (condition as HirInstruction).inputs.single;
    final classes = classesOf(object, scope);
    if (holds) {
      scope.setClasses(object, classes?.intersection(passing) ?? passing);
    } else if (classes != null) {
      scope.setClasses(object, classes.difference(passing));
    }
  }

  /// Ends the block here.
  void end(HirTerminator terminator) {
    place!.block.end(terminator);
    place = null;
  }
}

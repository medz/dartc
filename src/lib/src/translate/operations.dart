import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';

import 'package:dartc_compiler/simd.dart';

import 'builder.dart';
import 'conversions.dart';
import 'scope.dart';
import 'types.dart';

/// Translates calls that stand for operations, in the runtime and the SDK.
final class OperationTranslator(
  final ProgramScope _scope,
  final FunctionBuilder _builder,
  final Evaluator _evaluator,
) {
  static final _elements = {
    for (final element in HirElement.values)
      element.name[0].toUpperCase() + element.name.substring(1): element,
  };

  /// The operation that a direct call of [element] stands for at [node].
  static String? nameOf(ExecutableElement element, InvocationExpression node) =>
      switch ('${element.library.uri}') {
        'dart:_heap/machine.dart' ||
        'dart:_heap/objects.dart' => element.displayName,
        // The official sources use this for what they know.
        'dart:_internal' when element.displayName == 'unsafeCast' =>
          element.displayName,
        'dart:math'
            when element is TopLevelFunctionElement &&
                (element.name == 'min' || element.name == 'max') &&
                node.argumentList.arguments.every(
                  (a) =>
                      valueType(a.argumentExpression.staticType!) == .integer,
                ) =>
          element.name,
        _ => null,
      };

  /// The result of [node], which calls the operation [name], if it has one.
  HirValue? call(InvocationExpression node, String name) {
    final arguments = node.argumentList.arguments;
    HirValue argument(int index, HirType type) =>
        _evaluator.valueAs(arguments[index].argumentExpression, type);
    if (name == 'min' || name == 'max') {
      final a = argument(0, .integer), b = argument(1, .integer);
      final relation = name == 'min'
          ? HirRelation.lessOrEqual
          : HirRelation.greaterOrEqual;
      return _builder.choose(
        _builder.add(HirCompare(relation, a, b)),
        .integer,
        () => a,
        () => b,
      );
    }
    for (final operator in HirUnaryOperator.values) {
      if (operator.name != name) continue;
      return _builder.add(HirUnary(operator, argument(0, operator.operand)));
    }
    if (name.startsWith('load')) {
      if (_elements[name.substring(4)] case final element?) {
        final array = argument(0, .reference), index = argument(1, .integer);
        return _builder.add(HirLoadElement(element, array, index));
      }
    }
    if (name.startsWith('store')) {
      if (_elements[name.substring(5)] case final element?) {
        final array = argument(0, .reference), index = argument(1, .integer);
        final value = argument(2, element.type);
        _builder.add(HirStoreElement(element, array, index, value));
        return null;
      }
    }
    return _special(node, name, argument);
  }

  HirValue? _special(
    InvocationExpression node,
    String name,
    HirValue Function(int index, HirType type) argument,
  ) {
    final arguments = node.argumentList.arguments;
    switch (name) {
      case 'simd':
        return _packed(node, argument(1, .reference), argument(2, .reference));
      case 'lengthOf':
        return _builder.add(HirLength(argument(0, .reference)));
      case 'newArray':
        final type = node.typeArgumentTypes!.single as InterfaceType;
        final class_ = type.element as ClassElement;
        return _newArray(node, class_, argument(0, .integer));
      case 'unsafeCast':
        final type = node.typeArgumentTypes!.single;
        return Conversions(_scope, _builder).coerce(
          argument(0, .reference),
          valueType(type) ??
              (throw _builder.unit.unsupported(node, 'a value of type $type')),
        );
      case 'isSubclassOfError':
        return _builder.add(
          HirIsInstance(_scope.errorTest, argument(0, .reference)),
        );
      case 'isUnsendable':
        return _builder.add(
          HirIsInstance(_scope.tests.unsendable, argument(0, .reference)),
        );
      case 'isAwaiterLinked':
        return _builder.add(
          HirIsInstance(_scope.tests.linked, argument(0, .reference)),
        );
      case 'awaiterPlaceOf' || 'awaiterLinkOf':
        final [place, link] = _scope.tests.awaiterLinked.ownFields;
        final field = name == 'awaiterPlaceOf' ? place : link;
        return _builder.add(HirLoad(field, argument(0, .reference)));
      case 'applyFunction':
        return _builder.call(
          HirVirtualCall(_scope.applySelector, argument(0, .reference), [
            argument(1, .reference),
            argument(2, .reference),
            argument(3, .reference),
          ]),
        );
      case 'runEvents':
        return _builder.call(HirCall(_scope.runtime('runEventLoop'), const []));
      case 'dataAddress' || 'registerEvents' || 'rehashExpando':
        final function = _scope.runtime(name);
        return _builder.call(HirCall(function, [argument(0, .reference)]));
      case 'listAt':
        final type = node.typeArgumentTypes!.single as InterfaceType;
        return _builder.call(
          HirCall(_scope.runtime('external${type.element.displayName}'), [
            argument(0, .integer),
            argument(1, .integer),
          ]),
        );
      case 'usesNativeFinalizers':
        _scope.addNativeFinalizers();
        return null;
      case 'currentUri' || 'endEvents':
        return _builder.call(HirCall(_scope.runtime(name), const []));
      case 'exit':
        _builder.end(HirExit(argument(0, .integer)));
        return null;
      case 'throwWith':
        _builder.raise(argument(0, .reference), argument(1, .reference));
        return null;
      case 'coreClassNumber':
        final class_ = _coreClass(arguments.first);
        final level = _scope.levelOf(class_);
        return _builder.add(HirClassNumber(_scope.classAt(level)));
      case 'newCoreArray':
        final class_ = _coreClass(arguments.first);
        return _newArray(node, class_, argument(1, .integer));
    }
    return _machine(name, argument);
  }

  HirValue _packed(InvocationExpression node, HirValue left, HirValue right) {
    final type = node.typeArgumentTypes!.single as InterfaceType;
    final literal =
        node.argumentList.arguments.first.argumentExpression as StringLiteral;
    final op = SimdOp.values.byName(literal.stringValue!);
    final result = _builder.create(_scope.createdClass(type.element));
    _builder.add(HirPacked(op, result, left, right));
    return result;
  }

  HirValue? _machine(
    String name,
    HirValue Function(int index, HirType type) argument,
  ) {
    final op = HirMachineOp.values.byName(name);
    if (_forCallbacks.contains(op)) _scope.addCallbacks();
    if (op == .isolateEntry) _scope.addSpawning();
    if (op.providesNativeApi) _scope.addApi();
    if (op.providesNativeMessageEntry) _scope.addNativeMessageEntry();
    final call = _builder.add(
      HirMachine(op, [
        for (final (i, type) in op.parameters.indexed) argument(i, type),
      ]),
    );
    if (op == .trap || op == .resume) _builder.end(HirUnreachable());
    return call.type == null ? null : call;
  }

  /// What makes or waits for calls from C.
  static const _forCallbacks = <HirMachineOp>{
    .callbacks,
    .registerCallback,
    .releaseCallback,
    .takePosted,
    .waitPosted,
  };

  ClassElement _coreClass(Argument role) {
    final text = (role.argumentExpression as StringLiteral).stringValue!;
    return _builder.library.typeProvider.objectElement.library.classForRole(
      text,
    );
  }

  /// An array of [element] with the type arguments that [node] gives.
  HirValue _newArray(
    InvocationExpression node,
    ClassElement element,
    HirValue length,
  ) {
    final type = node.typeArgumentTypes!.single as InterfaceType;
    final array = _create(element, length);
    if (type.typeArguments.isNotEmpty) {
      final list =
          _scope.typeList(_builder, type.typeArguments) ??
          (throw _builder.unit.unsupported(node, 'these type arguments'));
      final field = _scope.argumentsOf(_scope.levelOf(element))!;
      _builder.add(HirStore(field, array, list));
    }
    return array;
  }

  HirValue _create(ClassElement element, HirValue length) {
    final class_ = _scope.createdClass(element);
    final array = _builder.call(HirNewArray(class_, length))!;
    for (final field in class_.fields) {
      if (field.type != .integer) continue;
      _builder.add(HirStore(field, array, _builder.add(HirConst(0))));
    }
    return array;
  }
}

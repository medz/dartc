part of '../dartc_frontend.dart';

extension on _Builder {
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

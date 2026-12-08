part of '../dartc_frontend.dart';

/// Where to report a library initializer that cannot complete on the new path.
final class BindingInitializer(TopLevelVariableElement variable, Expression e) {
  final String name = variable.displayName;
  final bool startsAtZero = e.computeConstantValue()?.value?.toIntValue() == 0;
  final bool isFinal = variable.isFinal;
  final String path = variable.firstFragment.libraryFragment.source.fullName;
  final _location = (e.root as CompilationUnit).lineInfo.getLocation(e.offset);
  int get line => _location.lineNumber;
  int get column => _location.columnNumber;
}

bool _binding(Element? accessor) =>
    accessor is PropertyAccessorElement &&
    accessor.isOriginVariable &&
    accessor.variable is TopLevelVariableElement &&
    _int(accessor.variable.type);

extension on _Builder {
  bool _directBinding(Expression target) => switch (target) {
    SimpleIdentifier() => true,
    PrefixedIdentifier(:final prefix) => _directReceiver(prefix),
    _ => false,
  };

  int _read(AstNode read, GetterElement get) {
    if (get.variable.isConst) {
      final value = get.variable.computeConstantValue()?.toIntValue();
      if (value == null) throw const _OutsideSlice();
      return _define(IntLiteral(value));
    }
    final getter = request(get, []);
    if (assigned.isLazy(getter)) {
      final setter = get.variable.setter;
      if (_current.definitions.lastOrNull?.$2
          case StaticCall(:final target, :final arguments)
          when setter != null && target == declarationOf(setter)) {
        return arguments.single;
      }
      if (assigned.before(read, getter)) {
        return _define(ReadBinding((getter: getter, bound: false)));
      }
    }
    return _define(StaticCall(getter, []));
  }

  int _update(
    CompoundAssignmentExpression node,
    String op, {
    Expression? rhs,
    bool postfix = false,
  }) {
    final setter = node.writeElement as SetterElement;
    if (op == '=') return _assign(setter, rhs!);
    final old = _read(node, node.readElement as GetterElement);
    if (op == '??=') return old;
    if (rhs != null && !_int(rhs.staticType)) throw const _OutsideSlice();
    final right = rhs == null ? _define(IntLiteral(1)) : _expression(rhs);
    final binary = switch (op) {
      '++' => '+',
      '--' => '-',
      _ => op.substring(0, op.length - 1),
    };
    final value = _integerOp(binary, old, right);
    _define(StaticCall(request(setter, [_Value.integer]), [value]));
    return postfix ? old : value;
  }

  MirFunction? accessor(
    Declaration id,
    Declaration getter,
    Expression init,
    bool startsAtZero,
  ) {
    final writes = element is SetterElement;
    final value = (getter: getter, bound: false);
    final bound = (getter: getter, bound: true);
    // A proven zero already has its value in a fresh zero-filled isolate.
    final lazy = !startsAtZero;
    _current = _block(writes ? 1 : 0);
    if (!writes && lazy) {
      final test = _define(ReadBinding(bound));
      final ready = _block(), initialize = _block();
      _current.end = Branch(test, Edge(ready.id), Edge(initialize.id));
      _current = ready;
      ready.end = Return(_define(ReadBinding(value)));
      _current = initialize;
    } else if (!writes) {
      _current.end = Return(_define(ReadBinding(value)));
      return _finish(id);
    }
    try {
      final result = writes ? _current.parameters.single : _expression(init);
      _define(WriteBinding(value, result));
      if (lazy) _define(WriteBinding(bound, _define(IntLiteral(1))));
      _current.end = Return(result);
      return _finish(id);
    } on _OutsideSlice {
      return null;
    }
  }
}

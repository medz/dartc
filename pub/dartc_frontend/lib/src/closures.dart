part of '../dartc_frontend.dart';

ExecutableElement _localOwner(LocalFunctionElement local) {
  for (
    var f = local.firstFragment.enclosingFragment;
    f != null;
    f = f.enclosingFragment
  ) {
    if (f.element case final ExecutableElement owner) return owner;
  }
  throw const _OutsideSlice();
}

/// A target identifies executable code. Its context is the receiver or a
/// particular activation of the function that declared the captured variables.
final class _Target(
  final ExecutableElement element,
  final _Class? receiver,
  final int tag,
) {}

final class _Functions(final List<_Target> targets) implements _Kind {
  @override
  String get key => 'fn${targets.map((t) => t.tag).join("|")}';
}

_Functions _functions(Iterable<_Target> targets) => _Functions(
  targets.toSet().toList()..sort((a, b) => a.tag.compareTo(b.tag)),
);

final class _Closures(final _FunctionSources sources) {
  final literals = <LocalFunctionElement, FunctionExpression>{};
  final _targets = <(ExecutableElement, _Class?), _Target>{};
  final _plans = <ExecutableElement, _CapturePlan>{};

  _Target target(ExecutableElement element, [_Class? receiver]) =>
      _targets.putIfAbsent((
        element,
        receiver,
      ), () => _Target(element, receiver, sources.tag(heap: receiver != null)));

  _CapturePlan plan(ExecutableElement owner) => _plans.putIfAbsent(owner, () {
    final result = _CapturePlan(owner, literals);
    final body = sources.bodyOf(owner);
    if (body != null && !owner.library.isInSdk) {
      if (body is ExpressionFunctionBody) result.returned(body.expression);
      body.accept(result);
    }
    return result;
  });

  /// A factory initializes storage provided by its caller. Its return must
  /// denote a closure created in this activation with the known capture layout.
  _Target factory(ExecutableElement e) {
    final p = plan(e);
    final returned = {
      for (final expression in p.returns) p.literal(expression),
    };
    if (returned.length != 1 || returned.single == null) {
      throw const _OutsideSlice();
    }
    return target(returned.single!);
  }
}

/// Walk declarations in source order, stopping a block at an abrupt statement.
abstract class _ReachableVisitor() extends RecursiveAstVisitor<void> {
  @override
  void visitBlock(Block node) => _stops(node);

  bool _stops(Statement statement) {
    switch (statement) {
      case Block(:final statements):
        return statements.any(_stops);
      case IfStatement(
        :final expression,
        :final caseClause,
        :final thenStatement,
        :final elseStatement,
      ):
        expression.accept(this);
        caseClause?.accept(this);
        final yes = _stops(thenStatement);
        final no = elseStatement != null && _stops(elseStatement);
        return yes && no;
      default:
        statement.accept(this);
        return statement is ReturnStatement ||
            statement is ExpressionStatement &&
                _neverCompletes(statement.expression);
    }
  }
}

final class _CapturePlan(
  final ExecutableElement owner,
  final Map<LocalFunctionElement, FunctionExpression> literals,
) extends _ReachableVisitor {
  final slots = <VariableElement, int>{};
  final writes = <VariableElement, List<int>>{};

  void _write(CompoundAssignmentExpression e) {
    if (e.writeElement case final VariableElement v when v is LocalElement) {
      (writes[v] ??= []).add(e.offset);
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _write(node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _write(node);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _write(node);
    super.visitPostfixExpression(node);
  }

  /// The first use of each captured variable in a closure.
  final uses = <VariableElement, AstNode>{};
  final returns = <Expression?>[];
  final _aliases = <Element, Expression>{};

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final child = node.declaredFragment?.element;
    if (child is! LocalFunctionElement) return;
    literals[child] = node;
    node.body.accept(_FreeVariables(owner, slots, uses));
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    returned(node.expression);
    super.visitReturnStatement(node);
  }

  void returned(Expression? expression) {
    if (expression == null || !_neverCompletes(expression)) {
      returns.add(expression);
    }
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final variable = node.declaredFragment?.element;
    if (variable != null &&
        variable.isFinal &&
        !variable.isLate &&
        node.initializer != null) {
      _aliases[variable] = node.initializer!;
    }
    super.visitVariableDeclaration(node);
  }

  LocalFunctionElement? literal(Expression? node) {
    while (node != null) {
      switch (node) {
        case ParenthesizedExpression(:final expression):
          node = expression;
        case ConditionalExpression(
          :final thenExpression,
          :final elseExpression,
        ):
          node = _neverCompletes(thenExpression)
              ? elseExpression
              : _neverCompletes(elseExpression)
              ? thenExpression
              : null;
        case SimpleIdentifier(:final element):
          node = _aliases[element];
        case FunctionExpression():
          final e = node.declaredFragment?.element;
          return e is LocalFunctionElement && _localOwner(e) == owner
              ? e
              : null;
        default:
          return null;
      }
    }
    return null;
  }
}

final class _FreeVariables(
  final ExecutableElement owner,
  final Map<VariableElement, int> slots,
  final Map<VariableElement, AstNode> uses,
) extends _ReachableVisitor {
  void _use(Element? e, AstNode node) {
    if (e is VariableElement &&
        e is LocalElement &&
        e.enclosingElement == owner) {
      slots.putIfAbsent(e, () => slots.length);
      uses.putIfAbsent(e, () => node);
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _use(node.element, node);

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _use(node.writeElement, node.leftHandSide);
    super.visitAssignmentExpression(node);
  }
}

extension on _Builder {
  _Closures get closures => sources.closures;

  void _contexts() {
    final count = element.formalParameters.length;
    if (element case final LocalFunctionElement local) {
      final parent = _localOwner(local);
      _bindContext(closures.plan(parent), _current.parameters.first);
    }
    final plan = closures.plan(element);
    if (!_managed && _valueType(element.returnType) == _Value.function) {
      closures.factory(element);
      _context =
          _current.parameters[count +
              (_hasReceiver(element) || element is LocalFunctionElement
                  ? 1
                  : 0)];
    } else if (plan.slots.isNotEmpty) {
      _context = _define(NewCells(plan.slots.length));
    }
    if (_context case final area?) {
      _bindContext(plan, area);
      for (final p in element.formalParameters) {
        if (_cells[p] case final cell?) {
          _define(WriteCell(cell.$1, cell.$2, _locals[p]!));
        }
      }
    }
  }

  void _bindContext(_CapturePlan plan, ValueId area) {
    for (final e in plan.slots.entries) {
      if (!_int(e.key.type) || e.key.isLate) {
        at = plan.uses[e.key];
        throw const _OutsideSlice();
      }
      _cells[e.key] = (area, e.value);
      _kinds[e.key] = _Value.integer;
    }
  }

  _Functions? _functionKind(Expression node) {
    if (node is ConstructorReference) {
      final name = node.constructorName, e = name.element;
      if (e == null ||
          !e.isGenerative ||
          e.enclosingElement.typeParameters.isNotEmpty ||
          name.type.type?.alias?.element.typeParameters.isNotEmpty == true ||
          !_directConstructor(name)) {
        throw const _OutsideSlice();
      }
      return _Functions([closures.target(e.baseElement)]);
    }
    if (node is FunctionExpression) {
      final e = node.declaredFragment?.element;
      if (e is! LocalFunctionElement || !closures.literals.containsKey(e)) {
        return null;
      }
      return _Functions([closures.target(e)]);
    }
    if (node case MethodInvocation(
      methodName: SimpleIdentifier(element: final TopLevelFunctionElement e),
    )) {
      return _Functions([closures.factory(e)]);
    }
    if (node is! SimpleIdentifier &&
        node is! PrefixedIdentifier &&
        node is! PropertyAccess) {
      return null;
    }
    final (source, member) = _property(node);
    if (member.element case final TopLevelFunctionElement e) {
      if (!_directReceiver(source)) return null;
      return _Functions([closures.target(e)]);
    }
    if (member.element case final MethodElement e when _hasReceiver(e)) {
      final kind = source == null
          ? (_hasReceiver(element) ? _receiverKind : null)
          : _kind(source);
      if (kind is! _Instances) return null;
      return _functions([
        for (final c in kind.classes) _extracted(e, source, c),
      ]);
    }
    return null;
  }

  _Target _extracted(MethodElement method, Expression? source, _Class c) {
    final e = source is SuperExpression
        ? method
        : c.element.lookUpConcreteMethod(method.name!, element.library);
    if (e == null) throw const _OutsideSlice();
    return closures.target(e.baseElement, c);
  }

  ValueId _functionValue(Expression node, _Functions kind) {
    if (node is ConstructorReference) return _define(IntLiteral(0));
    if (node is FunctionExpression) {
      // The target alone identifies a literal with no captured cells.
      return _context ?? _define(IntLiteral(0));
    }
    final (source, member) = _property(node);
    if (member.element is TopLevelFunctionElement) {
      return _define(IntLiteral(0));
    }
    final (receivers, value) = _receiver(source);
    if (kind.targets.length == 1) return value;
    final method = member.element as MethodElement;
    return _selectTarget(
      receivers.classes,
      value,
      (c) => c.tag,
      (c) => _pack(_extracted(method, source, c), value),
    );
  }

  /// Keeps the context of one of several targets. A receiver is traced
  /// through it, so it then lives on the heap; a captured activation stays
  /// in the frame.
  ValueId _pack(_Target target, ValueId context) {
    final receiver = target.receiver != null;
    if (receiver) sources.layouts[target.tag] = const (strong: [0], weak: null);
    final object = _define(
      NewInstance(target.tag, 1, storage: receiver ? .heap : .frame),
    );
    _define(WriteField(object, 0, context, reference: receiver));
    return object;
  }

  ValueId _joined(Expression branch, _Kind? result) {
    final value = _expression(branch, passing: result == _Value.managed);
    if (result is _Shapes) return _represented(branch, value, result);
    if (_neverCompletes(branch)) throw const _OutsideSlice();
    if (result is _Functions && result.targets.length > 1) {
      if (_kind(branch) case _Functions(targets: [final target])) {
        return _pack(target, value);
      }
    }
    return value;
  }

  ValueId _selectTarget<T>(
    List<T> choices,
    ValueId value,
    int Function(T) tag,
    ValueId Function(T) emit,
  ) => _selectByTag(
    choices.length,
    () => _define(ClassTag(value)),
    (i) => tag(choices[i]),
    (lo, hi) => lo + 1 == hi ? emit(choices[lo]) : null,
  );

  ValueId _functionEquals(
    _Functions a,
    ValueId left,
    _Functions b,
    ValueId right,
  ) {
    if (!a.targets.any(b.targets.contains)) return _define(IntLiteral(0));
    ValueId context(_Functions k, ValueId v) =>
        k.targets.length == 1 ? v : _define(ReadField(v, 0));
    ValueId tag(_Functions k, ValueId v) => k.targets.length == 1
        ? _define(IntLiteral(k.targets.single.tag))
        : _define(ClassTag(v));
    final same = _define(WordEquals(context(a, left), context(b, right)));
    if (a.targets.length == 1 && b.targets.length == 1) return same;
    return _define(
      IntMultiply(same, _define(WordEquals(tag(a, left), tag(b, right)))),
    );
  }

  ValueId _cellUpdate(
    CompoundAssignmentExpression node,
    String op, [
    Expression? rhs,
  ]) {
    final cell = _cells[node.writeElement]!;
    if (rhs != null && _kind(rhs) != _Value.integer) {
      throw const _OutsideSlice();
    }
    final old = op == '=' ? null : _define(ReadCell(cell.$1, cell.$2));
    if (op == '??=') return old!;
    final right = rhs == null ? _define(IntLiteral(1)) : _expression(rhs);
    final value = old == null
        ? right
        : _integerOp(
            switch (op) {
              '++' => '+',
              '--' => '-',
              _ => op.substring(0, op.length - 1),
            },
            old,
            right,
          );
    _define(WriteCell(cell.$1, cell.$2, value));
    return node is PostfixExpression ? old! : value;
  }
}

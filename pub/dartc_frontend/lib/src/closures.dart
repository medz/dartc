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

final class _Closures(final LibraryMir sources) {
  final literals = <LocalFunctionElement, FunctionExpression>{};
  final _targets = <(ExecutableElement, _Class?), _Target>{};
  final _plans = <ExecutableElement, _CapturePlan>{};
  final _environments = <_CapturePlan, int>{};

  /// An all-scalar context stays in its caller's frame. Other contexts
  /// have one traced slot per general word, shared by all closures in the
  /// activation. The closure itself keeps the environment alive.
  int environment(_CapturePlan plan) => _environments.putIfAbsent(
    plan,
    () => sources._traced((
      strong: [
        for (final e in plan.slots.entries)
          if (_rawCell(e.key) == null) e.value,
      ],
      weak: null,
    )),
  );

  bool traced(ExecutableElement e) =>
      sources._closed &&
      e is LocalFunctionElement &&
      plan(_localOwner(e)).traced;

  _Target target(ExecutableElement element, [_Class? receiver]) =>
      _targets.putIfAbsent(
        (element, receiver),
        () => _Target(
          element,
          receiver,
          sources._tag(heap: receiver != null || traced(element)),
        ),
      );

  /// One activation of a constructor evaluates the initializing expressions of
  /// the fields, then runs its initializer list and its body. The plan leaves
  /// out the expressions. They cannot assign a parameter, and a closure in one
  /// is refused, since its target would need an owner for each constructor.
  /// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)
  _CapturePlan plan(ExecutableElement owner) => _plans.putIfAbsent(owner, () {
    final result = _CapturePlan(owner, literals);
    if (owner is ConstructorElement) {
      final source = sources._objects
          .of(owner.enclosingElement)
          .constructors[owner];
      for (final node in [...?source?.initializers, ?source?.body]) {
        node.accept(result);
      }
    } else if (!owner.library.isInSdk) {
      sources._bodyOf(owner)?.accept(result);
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
  bool native = false;
  late final traced = slots.keys.any((v) => _rawCell(v) == null);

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
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_ffi(node.staticType, 'NativeCallable')) native = true;
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final child = node.declaredFragment?.element;
    if (child is! LocalFunctionElement) return;
    literals[child] = node;
    node.body.accept(_FreeVariables(owner, slots, uses));
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    _returned(node.expression);
    super.visitExpressionFunctionBody(node);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    _returned(node.expression);
    super.visitReturnStatement(node);
  }

  void _returned(Expression? expression) {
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
      if (_ffi(e.type, 'NativeCallable')) return;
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
  _Closures get closures => sources._closures;

  ValueId _newContext(_CapturePlan plan) {
    if (_inspects && plan.traced) {
      return _define(
        NewInstance(
          closures.environment(plan),
          plan.slots.length,
          storage: .heap,
        ),
      );
    }
    // One activation of main owns the scalar slots. A native listener
    // may still need them when main's stack frame has gone away.
    if (_inspects && plan.owner == sources.entry && plan.native) {
      return _define(StaticCall(callbackStorage, []));
    }
    return _define(NewCells(plan.slots.length));
  }

  void _contexts() {
    final count = element.formalParameters.length;
    if (element case final LocalFunctionElement local) {
      final parent = _localOwner(local);
      final plan = closures.plan(parent);
      final callback = _callback;
      if (callback == null) {
        _enclosingContext = _current.parameters.first;
      } else if (plan.slots.isNotEmpty) {
        _enclosingContext = plan.traced
            ? _define(
                StaticCall(callbackContext, [
                  _define(IntLiteral(callback.slot)),
                ], signature: const CallSignature(returnsReference: true)),
              )
            : _define(StaticCall(callbackStorage, []));
      }
      if (_enclosingContext case final area?) _bindContext(plan, area);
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
      _context = _newContext(plan);
    }
    if (_context case final area?) {
      _bindContext(plan, area);
    }
  }

  void _bindContext(_CapturePlan plan, ValueId area) {
    for (final e in plan.slots.entries) {
      final raw = _rawCell(e.key);
      if (raw == null && !_heapCell(e.key) || e.key.isLate) {
        at = plan.uses[e.key];
        throw const _OutsideSlice();
      }
      _cells[e.key] = (area: area, slot: e.value, heap: plan.traced);
      _kinds.putIfAbsent(
        e.key,
        () => raw ?? _listOf(e.key.type) ?? _Value.managed,
      );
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
    if (member.element case final LocalFunctionElement e
        when _inspects &&
            (_localOwner(e) == element || _sibling(e)) &&
            closures.literals.containsKey(e)) {
      return _Functions([closures.target(e)]);
    }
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

  bool _sibling(LocalFunctionElement target) =>
      element is LocalFunctionElement &&
      _localOwner(target) == _localOwner(element as LocalFunctionElement);

  ValueId _functionValue(Expression node, _Functions kind) {
    if (node case SimpleIdentifier(element: final LocalFunctionElement target)
        when _sibling(target)) {
      // Siblings and recursive calls share the enclosing activation.
      // A native entry recovers it from registration instead of an argument.
      return _enclosingContext ?? _define(IntLiteral(0));
    }
    if (node is ConstructorReference) return _define(IntLiteral(0));
    if (node is FunctionExpression ||
        node is SimpleIdentifier && node.element is LocalFunctionElement) {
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

  /// A packed closure traces its receiver or heap environment. Only raw
  /// frame addresses can stay in an untraced, frame-local wrapper.
  ValueId _pack(_Target target, ValueId context) {
    final traced = target.receiver != null || closures.traced(target.element);
    if (traced) sources.layouts[target.tag] = const (strong: [0], weak: null);
    final object = _define(
      NewInstance(target.tag, 1, storage: traced ? .heap : .frame),
    );
    _define(WriteField(object, 0, context, reference: traced));
    return object;
  }

  ValueId _joined(Expression branch, _Kind? result) {
    final value = _expression(branch, passing: result == _Value.managed);
    if (result == _Value.managed) return _toGeneral(value, _kind(branch));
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
}

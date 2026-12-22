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
  final _Routine routine,
  final _Class? receiver,
  final int tag,
) {
  ExecutableElement get element => routine.element;
}

/// The functions that a value can be, or none if they are not known. One
/// target needs only its context. With more, the word is an object whose
/// class tag names the target.
final class const _Functions(final List<_Target> targets) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => 'fn${targets.map((t) => t.tag).join("|")}';

  @override
  bool operator ==(Object other) => other is _Functions && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

_Functions _functions(Iterable<_Target> targets) => _Functions(
  targets.toSet().toList()..sort((a, b) => a.tag.compareTo(b.tag)),
);

final class _Closures(final LibraryMir sources) {
  final literals = <LocalFunctionElement, FunctionExpression>{};
  final _targets = <(_Routine, _Class?), _Target>{};
  final _plans = <_Routine, _CapturePlan>{};
  final _environments = <_CapturePlan, int>{};

  /// An all-scalar context stays in its caller's frame. Other contexts
  /// have one slot for each lane, shared by all closures in the
  /// activation. The closure itself keeps the environment alive.
  int environment(_CapturePlan plan) => _environments.putIfAbsent(
    plan,
    () => sources._traced((
      strong: [
        // Binding the context refuses a variable without a kind.
        for (final (:kind, :slot) in plan.slots.values)
          for (final (i, lane) in (kind?.lanes ?? const <Lane>[]).indexed)
            if (lane.traced) slot + i,
      ],
      weak: null,
    )),
  );

  bool traced(_Routine routine) =>
      routine.element is LocalFunctionElement && plan(routine.outer).traced;

  _Target target(_Routine routine, [_Class? receiver]) => _targets.putIfAbsent(
    (routine, receiver),
    () => _Target(
      routine,
      receiver,
      sources._tag(heap: receiver != null || traced(routine)),
    ),
  );

  /// One activation of a constructor evaluates the initializing expressions of
  /// the fields, then runs its initializer list and its body. The plan leaves
  /// out the expressions. They cannot assign a parameter, and a closure in one
  /// is refused, since its target would need an owner for each constructor.
  /// [Execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4473-L4511)
  _CapturePlan plan(_Routine part) => _plans.putIfAbsent(part.whole, () {
    final routine = part.whole;
    final owner = routine.element;
    if (!sources._declarations.complete(owner.library)) {
      throw const _OutsideSlice();
    }
    final result = _CapturePlan(routine, literals, sources);
    if (owner is ConstructorElement && owner.isGenerative) {
      final source = sources._declarations.constructors[owner];
      for (final node in [...?source?.initializers, ?source?.body]) {
        node.accept(result);
      }
    } else {
      sources._bodyOf(owner)?.accept(result);
    }
    return result;
  });

  /// A factory initializes storage provided by its caller. Its return must
  /// denote a closure created in this activation with the known capture layout.
  _Target factory(_Routine routine) {
    final p = plan(routine);
    final returned = {
      for (final expression in p.returns) p.literal(expression),
    };
    if (returned.length != 1 || returned.single == null) {
      throw const _OutsideSlice();
    }
    return target(_Routine(returned.single!, routine.types));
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
  final _Routine routine,
  final Map<LocalFunctionElement, FunctionExpression> literals,
  final LibraryMir sources,
) extends _ReachableVisitor {
  ExecutableElement get owner => routine.element;
  bool native = false;

  /// The declared kind of each captured variable and its first word, once
  /// the whole body has been visited.
  late final slots = _layout();
  late final int size = slots.values.fold(
    0,
    (n, s) => n + (s.kind?.lanes.length ?? 0),
  );
  late final bool traced = slots.values.any(
    (s) => s.kind?.lanes.any((lane) => lane.traced) ?? true,
  );

  Map<VariableElement, ({_Kind? kind, int slot})> _layout() {
    var next = 0;
    final result = <VariableElement, ({_Kind? kind, int slot})>{};
    for (final v in uses.keys) {
      // A closure cannot evaluate an initializer in the scope around it.
      final kind = lateInitializers.containsKey(v)
          ? null
          : sources._captureKind(routine.resolve(v.type), late: v.isLate);
      result[v] = (kind: kind, slot: next);
      next += kind?.lanes.length ?? 0;
    }
    return result;
  }

  late final writes = _allWrites();
  final _writes = <VariableElement, List<int>>{};

  /// What the first read of each late variable evaluates.
  final lateInitializers = <VariableElement, Expression>{};
  final _lateReads = <(VariableElement, int)>[];

  /// A read of a late variable can write it, and all that its initializer
  /// writes. That can read another one, so the reads are followed until no
  /// variable is added.
  Map<VariableElement, List<int>> _allWrites() {
    for (final (v, at) in _lateReads) {
      final reached = {v}, pending = [v];
      while (pending.isNotEmpty) {
        final init = lateInitializers[pending.removeLast()]!;
        bool within(int offset) => init.offset <= offset && offset < init.end;
        reached.addAll([
          for (final MapEntry(:key, :value) in _writes.entries)
            if (value.any(within)) key,
        ]);
        pending.addAll([
          for (final (read, offset) in _lateReads)
            if (within(offset) && reached.add(read)) read,
        ]);
      }
      for (final written in reached) {
        (_writes[written] ??= []).add(at);
      }
    }
    return _writes;
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element case final VariableElement v
        when lateInitializers.containsKey(v)) {
      _lateReads.add((v, node.offset));
    }
  }

  void _write(Element? variable, AstNode node) {
    if (variable is LocalElement && variable is VariableElement) {
      final v = _shared(variable) as VariableElement;
      (_writes[v] ??= []).add(node.offset);
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _write(node.writeElement, node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    _write(node.writeElement, node);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _write(node.writeElement, node);
    super.visitPostfixExpression(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) =>
      _write(node.element, node);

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
    node.body.accept(_FreeVariables(owner, uses));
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
    if (variable != null && variable.isLate && node.initializer != null) {
      lateInitializers[variable] = node.initializer!;
    }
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
  final Map<VariableElement, AstNode> uses,
) extends _ReachableVisitor {
  void _use(Element? e, AstNode node) {
    if (e is VariableElement &&
        e is LocalElement &&
        e.enclosingElement == owner) {
      if (_ffi(e.type, 'NativeCallable')) return;
      uses.putIfAbsent(_shared(e) as VariableElement, () => node);
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _use(node.element, node);

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _use(node.writeElement, node.leftHandSide);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) =>
      _use(node.element, node);
}

part of '../dartc_frontend.dart';

/// The function, or the variable outside every function, whose source holds
/// [local].
Element _localOwner(LocalFunctionElement local) {
  for (
    var f = local.firstFragment.enclosingFragment;
    f != null;
    f = f.enclosingFragment
  ) {
    switch (f.element) {
      case final ExecutableElement owner:
        return owner;
      case final PropertyInducingElement owner:
        return owner;
    }
  }
  throw const _OutsideSlice();
}

/// The function that declares [v]. A variable in the initializer of another one
/// is enclosed by that.
Element? _declarerOf(VariableElement v) => switch (v.enclosingElement) {
  final LocalVariableElement outer => _declarerOf(outer),
  final owner => owner,
};

/// What owns the outermost source around [e].
Element _rootOf(Element e) =>
    e is LocalFunctionElement ? _rootOf(_localOwner(e)) : e;

/// The code of a function object. A function that is [bound] to one value,
/// such as the receiver of a method, takes it as its first argument. The
/// object of a local function holds what that captures, and is itself that
/// argument.
final class _Target(
  final _Routine routine,
  final _Kind? bound,
  @override final int tag,
  @override final int size,
  @override final InstanceEdges edges,
  @override final int borrowed, {

  /// The type of its objects, whose type arguments can be open.
  required final DartType type,
}) extends _Reified {
  @override
  List<DartType> get arguments => routine.types;

  @override
  List<TypeParameterElement> get parameters => routine.parameters;

  ExecutableElement get element => routine.element;

  /// Two closurizations of a method are equal if the receivers are the same
  /// object, and two instances of a local function if they come from the same
  /// one. Closurizations of an extension method are not.
  /// [Instance methods](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15313-L15324)
  /// [Instantiation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13850-L13861)
  /// [Extensions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L7102-L7107)
  bool get comparesBound =>
      bound != null && (bound is _Functions || !_isExtension(element));

  /// Whether this holds the address of the object that it is bound to, which
  /// tells it from every other object.
  bool get bindsAddress => bound is _Functions || bound is _Instances;
}

/// A function object, whose class tag names its target. Either the [targets]
/// that it can have are known, or only the [type] it has.
final class _Functions(
  final List<_Target> targets, {
  final DartType? type,
  final bool nullable = false,
}) implements _Kind {
  bool get isOpen => type != null;

  _Functions _or({required bool nullable}) => nullable == this.nullable
      ? this
      : _Functions(targets, type: type, nullable: nullable);
  _Functions get nonNull => _or(nullable: false);
  _Functions get orNull => _or(nullable: true);

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key =
      'fn${switch (type) {
        final type? => '<${_typeKey(type)}>',
        null => _tagsKey(targets.map((t) => t.tag)),
      }}${nullable ? '?' : ''}';

  @override
  bool operator ==(Object other) => other is _Functions && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// A captured variable that can change, in storage of its own that whoever
/// captured it shares.
final class _Box(final _Kind held) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => 'box ${held.key}';

  @override
  bool operator ==(Object other) => other is _Box && other.held == held;

  @override
  int get hashCode => key.hashCode;
}

/// One captured variable, function or receiver, and its first field.
typedef _Capture = ({Element element, _Kind kind, int slot});

final class _Closures(final LibraryMir sources) {
  final literals = <LocalFunctionElement, FunctionExpression>{};
  final _targets = <(_Routine, String?), _Target>{};
  final _plans = <Element, _CapturePlan>{};
  final _captures = <_Routine, List<_Capture>>{};
  final _boxes = <String, int>{};

  Iterable<_Target> get targets => _targets.values;

  /// The variables that live in a [_Box].
  final boxed = <Element>{};

  /// Everything that some closure captures.
  final captured = <Element>{};

  /// The targets of the functions whose type alone is known somewhere.
  final opened = <_Target>{};

  late final _within = _Within(opened, (type) {
    final canBe = sources._instancesOf(type);
    return (_Target t) => canBe(t.type);
  }, (t) => t.tag);

  /// The functions of [type] that a value can be, once all are known.
  List<_Target> within(DartType type) => sources._ask(() => _within.of(type));

  _CapturePlan plan(Element e) {
    final root = _rootOf(e);
    return _plans[root] ??= _plan(root);
  }

  _CapturePlan _plan(Element root) {
    final declarations = sources._declarations;
    if (!declarations.complete(root.library!)) throw const _OutsideSlice();
    final result = _CapturePlan(root, this);
    final nodes = switch (root) {
      ConstructorElement(isGenerative: true) => [
        ...?declarations.constructors[root]?.initializers,
        declarations.constructors[root]?.body,
      ],
      final ExecutableElement e => [sources._bodyOf(e)],
      _ => [declarations.variables[root]?.initializer],
    };
    for (final node in nodes) {
      node?.accept(result);
    }
    result.finish();
    return result;
  }

  /// What the object of the local function [of] holds, by its element.
  /// The receiver goes by the class around it.
  List<_Capture> captures(_Routine of) => _captures[of] ??= () {
    final routine = of.canonical;
    final local = routine.element as LocalFunctionElement;
    final result = <_Capture>[];
    var slot = 0;
    for (final e in plan(local).free[local] ?? const <Element>{}) {
      final kind = _heldKind(routine, e);
      result.add((element: e, kind: kind, slot: slot));
      slot += kind.lanes.length;
    }
    return result;
  }();

  _Kind _heldKind(_Routine routine, Element e) {
    switch (e) {
      case final LocalFunctionElement f:
        return _Functions([target(local(f, routine))]);
      case final VariableElement v:
        final type = routine.resolve(v.type);
        final kind = sources._heldKind(type, late: v.isLate);
        if (kind == null) throw const _OutsideSlice();
        return boxed.contains(v) ? _Box(kind) : kind;
      case final InstanceElement owner:
        return sources._declared(routine.resolve(owner.thisType)) ??
            (throw const _OutsideSlice());
      default:
        throw const _OutsideSlice();
    }
  }

  /// The local function [f] of [outer].
  _Routine local(LocalFunctionElement f, _Scope outer) {
    final count = _Routine._parametersOf(f).length - f.typeParameters.length;
    final nth = outer is _Routine ? outer.nth : 0;
    return _Routine(f, outer.types.sublist(0, count), nth: nth);
  }

  _Target target(_Routine routine, [_Kind? bound]) =>
      _targets[(routine, bound?.key)] ??= () {
        final held = bound != null
            ? [(kind: bound, slot: 0)]
            : [
                if (routine.element is LocalFunctionElement)
                  for (final c in captures(routine))
                    (kind: c.kind, slot: c.slot),
              ];
        final InstanceEdges edges = (
          strong: [for (final c in held) ..._tracedLanes(c.kind, c.slot)],
          weak: null,
        );
        final borrowed = held.fold(
          0,
          (bits, c) => bits | _borrowedLanes(c.kind, c.slot),
        );
        final type = _typeOf(routine.canonical);
        return _Target(
          routine.canonical,
          bound,
          sources._traced(
            edges,
            borrowed: borrowed,
            tag: sources._tags.take(type, true),
          ),
          held.fold(0, (n, c) => n + c.kind.lanes.length),
          edges,
          borrowed,
          type: type,
        );
      }();

  /// The type of a function object made from [routine].
  DartType _typeOf(_Routine routine) {
    final e = routine.element;
    if (_isForeign(e) && e.isExternal) return routine.types.last;
    if (routine.alias case final alias? when routine.types.isEmpty) {
      return constructorType(e as ConstructorElement, alias);
    }
    final type = sources._functionTypeOf(e);
    final outer = routine.parameters.length - type.typeParameters.length;
    final own = routine.types.skip(outer).toList();
    return routine.resolve(own.isEmpty ? type : type.instantiate(own));
  }

  /// The class of a [_Box] that holds a [kind].
  int box(_Kind kind) {
    final borrowed = _borrowedLanes(kind, 0);
    final lanes = kind.lanes.map((l) => l.name).join(' ');
    return _boxes['$lanes $borrowed'] ??= sources._traced((
      strong: _tracedLanes(kind, 0),
      weak: null,
    ), borrowed: borrowed);
  }
}

extension on LibraryMir {
  FunctionType _functionTypeOf(ExecutableElement e) => switch (e) {
    ConstructorElement() => constructorType(e),
    MethodElement(isStatic: false) => closurizedType(
      e,
      e.library.typeProvider.objectQuestionType,
    ),
    _ => e.type,
  };
}

List<int> _tracedLanes(_Kind kind, int slot) => [
  for (final (i, lane) in kind.lanes.indexed)
    if (lane.traced) slot + i,
];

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

/// Which variables of the source of one [root] are written, and which of
/// them its closures share.
final class _CapturePlan(final Element root, final _Closures closures)
    extends _ReachableVisitor {
  /// What each local function captures, its nested ones included.
  final free = <LocalFunctionElement, Set<Element>>{};
  final writes = <VariableElement, List<int>>{};

  /// What the first read of each late variable evaluates.
  final lateInitializers = <VariableElement, Expression>{};
  final _lateReads = <(VariableElement, int)>[];
  final _inside = <LocalFunctionElement>[];

  /// The places of all writes in order, each with its variable by the number
  /// in [writes]. Nothing is added once the plan is finished.
  late final _places = [
    for (final (i, places) in writes.values.indexed)
      for (final at in places) (at: at, variable: i),
  ]..sort((a, b) => a.at - b.at);
  late final _written = writes.keys.toList();

  /// The variables that [node] writes, in the order of [writes].
  Iterable<VariableElement> writtenIn(AstNode node) {
    var low = 0, high = _places.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_places[middle].at < node.offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final found = <int>{};
    for (var i = low; i < _places.length && _places[i].at < node.end; i++) {
      found.add(_places[i].variable);
    }
    return (found.toList()..sort()).map((i) => _written[i]);
  }

  void finish() {
    _shareInitializers();
    _countReads();
    final captured = {for (final used in free.values) ...used};
    closures.captured.addAll(captured);
    closures.boxed.addAll(
      captured.whereType<VariableElement>().where(
        (v) => v.isLate || writes.containsKey(v),
      ),
    );
  }

  /// A closure that reads a late variable evaluates its initializer.
  void _shareInitializers() {
    for (final MapEntry(key: closure, value: used) in free.entries.toList()) {
      final pending = used.toList();
      while (pending.isNotEmpty) {
        final init = lateInitializers[pending.removeLast()];
        if (init == null) continue;
        final before = {...used};
        _inside
          ..clear()
          ..add(closure);
        init.accept(_InitializerNames(this, init));
        _inside.clear();
        pending.addAll(used.difference(before));
      }
    }
  }

  /// A read of a late variable can write it, and all that its initializer
  /// writes. That can read another one, so the reads are followed until no
  /// variable is added.
  void _countReads() {
    for (final (v, at) in _lateReads) {
      final reached = {v}, pending = [v];
      while (pending.isNotEmpty) {
        final init = lateInitializers[pending.removeLast()]!;
        bool within(int offset) => init.offset <= offset && offset < init.end;
        reached.addAll([
          for (final MapEntry(:key, :value) in writes.entries)
            if (value.any(within)) key,
        ]);
        pending.addAll([
          for (final (read, offset) in _lateReads)
            if (within(offset) && reached.add(read)) read,
        ]);
      }
      for (final written in reached) {
        (writes[written] ??= []).add(at);
      }
    }
  }

  /// Every function between [e] and its use captures it. A function has
  /// itself as its first argument.
  void _use(Element? e, Element? owner) {
    if (e == null) return;
    for (final f in _inside.reversed) {
      if (f == owner || f == e) return;
      (free[f] ??= {}).add(e);
    }
  }

  void _useName(Element? e, Identifier node) {
    switch (e) {
      case LocalFunctionElement():
        _use(e, _localOwner(e));
      case VariableElement() when e is LocalElement:
        final v = _shared(e) as VariableElement;
        if (lateInitializers.containsKey(v)) _lateReads.add((v, node.offset));
        _use(v, _declarerOf(v));
      case final e? when _isOfThis(e, node):
        _useThis();
      default:
        break;
    }
  }

  /// The receiver, which goes by the class whose source this is.
  void _useThis() {
    if (root.enclosingElement case final InstanceElement owner) {
      _use(owner, null);
    }
  }

  void _write(Element? variable, AstNode node) {
    if (variable is LocalElement && variable is VariableElement) {
      final v = _shared(variable) as VariableElement;
      (writes[v] ??= []).add(node.offset);
      _use(v, _declarerOf(v));
    } else if (node
        case AssignmentExpression(leftHandSide: Identifier name) ||
            PrefixExpression(operand: Identifier name) ||
            PostfixExpression(operand: Identifier name)) {
      _useName(variable, name);
    }
  }

  @override
  void visitThisExpression(ThisExpression node) => _useThis();

  @override
  void visitSuperExpression(SuperExpression node) => _useThis();

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) =>
      _useName(node.element, node);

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

  @override
  void visitForEachPartsWithIdentifier(ForEachPartsWithIdentifier node) {
    _write(node.identifier.element, node);
    super.visitForEachPartsWithIdentifier(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    final child = node.declaredFragment?.element;
    if (child is! LocalFunctionElement) return;
    closures.literals[child] = node;
    _inside.add(child);
    node.body.accept(this);
    _inside.removeLast();
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final variable = node.declaredFragment?.element;
    if (variable != null && variable.isLate && node.initializer != null) {
      lateInitializers[variable] = node.initializer!;
    }
    super.visitVariableDeclaration(node);
  }
}

/// Whether [node] names the member [e] of `this` without saying so.
bool _isOfThis(Element e, Identifier node) =>
    e is ExecutableElement &&
    !e.isStatic &&
    e is! ConstructorElement &&
    e.enclosingElement is InstanceElement &&
    _isUnqualified(node);

/// Whether nothing stands before the name [node].
bool _isUnqualified(Identifier node) => switch (node.parent) {
  PropertyAccess(:final propertyName) => propertyName != node,
  PrefixedIdentifier(:final identifier) => identifier != node,
  MethodInvocation(:final methodName, :final realTarget) =>
    methodName != node || realTarget == null,
  ConstructorName() => false,
  _ => true,
};

/// The names in the [initializer] of a late variable, which count as uses where
/// that is read, but for those that it declares itself.
final class _InitializerNames(
  final _CapturePlan plan,
  final Expression initializer,
) extends _ReachableVisitor {
  void _use(Element e, Element? owner) {
    final at = e.firstFragment.offset;
    final isOwn =
        e is LocalElement && initializer.offset <= at && at < initializer.end;
    if (!isOwn) plan._use(e, owner);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    switch (node.element) {
      case final LocalFunctionElement f:
        _use(f, _localOwner(f));
      case final VariableElement v when v is LocalElement:
        _use(_shared(v), _declarerOf(v));
      case final e? when _isOfThis(e, node):
        plan._useThis();
    }
  }

  @override
  void visitThisExpression(ThisExpression node) => plan._useThis();

  @override
  void visitFunctionExpression(FunctionExpression node) {
    for (final e
        in plan.free[node.declaredFragment?.element] ?? const <Element>{}) {
      _use(e, null);
    }
  }
}

part of '../dartc_frontend.dart';

/// What owns the outermost source around [e].
Element _rootOf(Element e) => e is LocalFunctionElement ? _rootOf(e.owner) : e;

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
  /// [Instance methods](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15315-L15326)
  /// [Instantiation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13852-L13863)
  /// [Extensions](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L7104-L7109)
  bool get comparesBound =>
      bound != null && (bound is _Functions || !_isExtension(element));

  /// Whether this holds the address of the object that it is bound to, which
  /// tells it from every other object.
  bool get bindsAddress => switch (bound) {
    _Functions() => true,
    _Instances(:final classes) => !classes.any((c) => c.element.isLanes),
    _ => false,
  };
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
        final type? => '<${type.key}>',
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
  final opened = <int, _Target>{};

  /// The functions that a program has as any object. Only their names show
  /// where the text of any object is made. The libraries keep others so.
  final shows = <_Functions>{};

  late final _within = _FunctionsWithin();

  void open(_Target t) {
    if (opened.containsKey(t.tag)) return;
    opened[t.tag] = t;
    _within.add(t);
  }

  /// The functions of [type] that a value can be, once all are known.
  List<_Target> within(DartType type) => sources._ask(
    () {
      sources._recall?.functions(type);
      return _within.of(type);
    },
    .functions,
    type,
  );

  /// The tags of all opened functions.
  List<int> get openTags => sources._ask(
    () => {
      ...opened.keys,
      for (final MapEntry(key: tag, :value)
          in (sources._recall?.old.targets ?? const {}).entries)
        if (value.isOpened) tag,
    }.toList(),
    .functionTags,
  );

  _CapturePlan plan(Element e) {
    final root = _rootOf(e);
    return _plans[root] ??= _plan(root);
  }

  _CapturePlan _plan(Element root) {
    final (source, nodes) = switch (root) {
      ConstructorElement(isGenerative: true) && final constructor => (
        constructor.source,
        [...constructor.initializers, constructor.body],
      ),
      final ExecutableElement e => (e.source, [e.body]),
      PropertyInducingElement(:final source, :final initializer) => (
        source,
        [initializer],
      ),
      _ => throw const _OutsideSlice(),
    };
    final result = _CapturePlan(root, source, this);
    for (final node in nodes) {
      if (!node.isNone) result.see(node);
    }
    return result..finish();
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
        final kind = sources._heldKind(
          type,
          late: v.isLate,
          made: creation(routine, v),
        );
        if (kind == null) throw const _OutsideSlice();
        return boxed.contains(v) ? _Box(kind) : kind;
      case final InstanceElement owner:
        return sources._declared(routine.resolve(owner.thisType)) ??
            (throw const _OutsideSlice());
      default:
        throw const _OutsideSlice();
    }
  }

  /// What the new object is that [v], captured by [of], always holds.
  InterfaceType? creation(_Routine of, VariableElement v) {
    if (boxed.contains(v)) return null;
    final own = plan(of.element);
    final init = own.initializers[v];
    return init == null ? null : sources._creationBy(own.source, init, of);
  }

  /// The local function [f] of [outer].
  _Routine local(LocalFunctionElement f, _Scope outer) {
    final count = _Routine._parametersOf(f).length - f.typeParameters.length;
    final nth = outer is _Routine ? outer.nth : 0;
    return _Routine(f, outer.types.sublist(0, count), nth: nth);
  }

  _Target target(_Routine routine, [_Kind? bound]) {
    if (bound != null && bound is! _Functions) routine = routine.closurized;
    final key = switch (routine.inherited) {
      final type? => '${bound?.key} ${type.key}',
      null => bound?.key,
    };
    return _targets[(routine, key)] ??= _makeTarget(routine, bound);
  }

  _Target _makeTarget(_Routine routine, _Kind? bound) {
    // Two targets for one function would not be equal.
    final e = routine.element, model = sources.model;
    if (routine.shape.contains(model.anyType) && sources._hasOwnTypes(e)) {
      model.sharing.share([e]);
    }
    final held = bound != null
        ? [(kind: bound, slot: 0)]
        : [
            if (routine.element is LocalFunctionElement)
              for (final c in captures(routine)) (kind: c.kind, slot: c.slot),
          ];
    final InstanceEdges edges = (
      strong: [for (final c in held) ..._tracedLanes(c.kind, c.slot)],
      weak: null,
    );
    final borrowed = held.fold(
      0,
      (bits, c) => bits | _borrowedLanes(c.kind, c.slot),
    );
    final canonical = routine.canonical, type = _typeOf(canonical);
    final tag = sources._tags.take((canonical, bound, type), type, .function);
    final made = _Target(
      canonical,
      bound,
      sources._traced(edges, borrowed: borrowed, tag: tag),
      held.fold(0, (n, c) => n + c.kind.lanes.length),
      edges,
      borrowed,
      type: type,
    );
    if (_outline) sources._layOut(made);
    return made;
  }

  /// The type of a function object made from [routine].
  DartType _typeOf(_Routine routine) {
    final e = routine.element;
    if (_isForeign(e) && e.isExternal) return routine.types.last;
    if (routine.alias case final alias? when routine.types.isEmpty) {
      return constructorType(e as ConstructorElement, alias);
    }
    final type = routine.inherited ?? sources._functionTypeOf(e);
    final outer = routine.parameters.length - type.typeParameters.length;
    final own = routine.types.skip(outer).toList();
    return routine.resolve(own.isEmpty ? type : type.instantiate(own));
  }

  /// The class of a [_Box] that holds a [kind].
  int box(_Kind kind) {
    final borrowed = _borrowedLanes(kind, 0);
    final lanes = kind.lanes.map((l) => l.name).join(' ');
    final name = '$lanes $borrowed';
    return _boxes[name] ??= sources._traced(
      (strong: _tracedLanes(kind, 0), weak: null),
      borrowed: borrowed,
      name: name,
    );
  }
}

extension on LibraryMir {
  FunctionType _functionTypeOf(ExecutableElement e) => switch (e) {
    ConstructorElement() => constructorType(e),
    MethodElement(isStatic: false) => closurizedType(e),
    _ => e.type,
  };
}

List<int> _tracedLanes(_Kind kind, int slot) => [
  for (final (i, lane) in kind.lanes.indexed)
    if (lane.traced) slot + i,
];

/// Looks at a source in its order, but stops a block at a statement behind which
/// nothing runs.
abstract class _ReachableNodes(final Source source) {
  void see(Node node) {
    if (source.kind(node) == .block) {
      _stops(node);
    } else {
      parts(node);
    }
  }

  void parts(Node node) => eachPart(source.tree, node, see);

  bool _stops(Node statement) {
    final tree = source.tree;
    switch (source.kind(statement)) {
      case .block:
        return source.all(tree.leftPlace(statement)).any(_stops);
      case .branch:
        see(source.left(statement));
        final parts = tree.rightPlace(statement), other = tree.nodeAt(parts, 1);
        final yes = _stops(tree.nodeAt(parts, 0));
        final no = !other.isNone && _stops(other);
        return yes && no;
      case .returning || .rethrowing:
        see(statement);
        return true;
      case .expressionStatement:
        see(statement);
        return _neverCompletes(source.type(source.left(statement)));
      default:
        see(statement);
        return false;
    }
  }
}

/// Which variables of the source of one [root] are written, and which of
/// them its closures share.
final class _CapturePlan(
  final Element root,
  super.source,
  final _Closures closures,
) extends _ReachableNodes {
  /// What each local function captures, its nested ones included.
  var free = <LocalFunctionElement, Set<Element>>{};
  var writes = <VariableElement, List<int>>{};

  /// What each variable starts with that has an initializer, but for constants,
  /// whose lists cannot grow.
  var initializers = <VariableElement, Node>{};

  /// What the first read of each late variable evaluates.
  var lateInitializers = <VariableElement, Node>{};
  final _lateReads = <(VariableElement, int)>[];
  final _inside = <LocalFunctionElement>[];

  /// Whether the names of a pattern are those of variables that it sets.
  bool _isSet = false;

  /// The places of all writes in order, each with its variable by the number
  /// in [writes]. Nothing is added once the plan is finished.
  late final _places = [
    for (final (i, places) in writes.values.indexed)
      for (final at in places) (at, i),
  ]..sort((a, b) => a.$1 - b.$1);
  late final _written = writes.keys.toList();

  late final _firsts = <Node, int>{};

  /// The first of the nodes that [node] is made of, which are all those from
  /// there up to itself.
  int _firstOf(Node node) => _firsts[node] ??= () {
    var first = node.index;
    void see(Node part) {
      if (part.index < first) first = part.index;
      eachPart(source.tree, part, see);
    }

    see(node);
    return first;
  }();

  /// The variables that [node] writes, in the order of [writes].
  Iterable<VariableElement> writtenIn(Node node) {
    if (_places.isEmpty) return const [];
    final first = _firstOf(node);
    var low = 0, high = _places.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_places[middle].$1 < first) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final found = <int>{};
    for (var i = low; i < _places.length && _places[i].$1 <= node.index; i++) {
      found.add(_places[i].$2);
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
    // Most plans have nothing in these and last as long as the program.
    if (free.isEmpty) free = const {};
    if (writes.isEmpty) writes = const {};
    if (initializers.isEmpty) initializers = const {};
    if (lateInitializers.isEmpty) lateInitializers = const {};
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
        _InitializerNames(this, init).see(init);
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
        final first = _firstOf(init);
        bool within(int at) => first <= at && at <= init.index;
        reached.addAll([
          for (final MapEntry(:key, :value) in writes.entries)
            if (value.any(within)) key,
        ]);
        pending.addAll([
          for (final (read, at) in _lateReads)
            if (within(at) && reached.add(read)) read,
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

  void _useName(Node node, Meaning meaning) {
    switch (meaning.kind) {
      case .local:
        final e = source.local(meaning.local);
        if (lateInitializers.containsKey(e)) {
          _lateReads.add((e as VariableElement, node.index));
        }
        _use(e, e.enclosingElement);
      case .instance || .extension:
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

  void _writeTo(Element variable, Node node) {
    if (variable is! VariableElement) return;
    (writes[variable] ??= []).add(node.index);
    _use(variable, variable.enclosingElement);
  }

  /// What the assignment [node] sets, if it is a name.
  void _write(Node node) {
    final target = source.left(node);
    if (source.kind(target) != .name) return;
    final meaning = source.body.written(target);
    meaning.kind == .local
        ? _writeTo(source.local(meaning.local), node)
        : _useName(target, meaning);
  }

  @override
  void see(Node node) {
    final kind = source.kind(node), tree = source.tree;
    switch (kind) {
      case .thisExpression || .superExpression:
        _useThis();
      case .name:
        _useName(node, source.body.meaning(node));
      case _ when kind.isAssignment || kind.isIncrement:
        _write(node);
        parts(node);
      case .assignPattern:
        final around = _isSet;
        _isSet = true;
        see(source.left(node));
        _isSet = around;
        see(source.right(node));
      case .namePattern when _isSet:
        if (source.localAt(node) case final set?) _writeTo(set, node);
      case .forIn || .awaitForIn:
        final target = tree.nodeAt(tree.leftPlace(node), 0);
        if (source.kind(target) == .name) {
          if (source.written(target) case final VariableElement set) {
            _writeTo(set, node);
          }
        }
        parts(node);
      case .forLoop:
        // In the order of the source, which is that of the variables.
        final head = tree.leftPlace(node);
        for (final part in [
          tree.nodeAt(head, 0),
          tree.nodeAt(head, 1),
          ...source.all(tree.placeAt(head, 2)),
          source.right(node),
        ]) {
          if (!part.isNone) see(part);
        }
      case .function when source.functions.containsKey(node):
        final child = source.functions[node]!;
        _inside.add(child);
        see(child.body);
        _inside.removeLast();
      case .variable when !source.right(node).isNone:
        if (source.localAt(node) case final LocalVariableElement variable) {
          final init = source.right(node);
          if (!variable.modifiers.has(.isConst)) initializers[variable] = init;
          if (variable.isLate) lateInitializers[variable] = init;
        }
        parts(node);
      default:
        super.see(node);
    }
  }
}

/// The names in the [initializer] of a late variable, which count as uses where
/// that is read, but for those that it declares itself.
final class _InitializerNames(final _CapturePlan plan, final Node initializer)
    extends _ReachableNodes {
  this : super(plan.source);

  void _use(Element e, Element? owner) {
    final node = switch (e) {
      LocalFunctionElement(:final node) => node,
      LocalVariableElement(:final node) => node,
      _ => Node.none,
    };
    final isOwn =
        plan._firstOf(initializer) <= node.index &&
        node.index <= initializer.index;
    if (!isOwn) plan._use(e, owner);
  }

  @override
  void see(Node node) {
    switch (source.kind(node)) {
      case .thisExpression:
        plan._useThis();
      case .name:
        final meaning = source.body.meaning(node);
        switch (meaning.kind) {
          case .local:
            final e = source.local(meaning.local);
            _use(e, e.enclosingElement);
          case .instance || .extension:
            plan._useThis();
          default:
            break;
        }
      case .function when source.functions.containsKey(node):
        for (final e
            in plan.free[source.functions[node]] ?? const <Element>{}) {
          _use(e, null);
        }
      default:
        super.see(node);
    }
  }
}

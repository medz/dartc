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
  @override required final bool holdsAll,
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
      holdsAll: sources.isSeparate,
    );
    if (sources.isSeparate) sources._layOut(made);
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

part of '../dartc_frontend.dart';

/// A function for values of the given [kinds]. An object goes by what holds
/// for all that calls pass there, and so does a type argument without code of
/// its own. The body is built again when a call passes one that this does not
/// cover.
final class _Instance(
  final Declaration id,
  final _Routine routine,
  var List<_Kind> kinds,
  final List<_Kind?> limits,

  /// The instance that first asked for this one.
  final Declaration? origin, {

  /// Whether the code follows from no call.
  required bool isSeparate,
}) extends _Unit {
  this
    : super(
        _Demand.of([
          for (final p in routine.parameters.take(routine.types.length)) p.own,
        ], isSeparate ? _placesOf(routine) : const []),
      );

  /// The one closed type that each type argument is in all calls so far, or
  /// null for another one.
  final List<DartType?> known = isSeparate
      ? List.filled(routine.types.length, null)
      : knownOf(routine.types);

  /// The type arguments that come with each call, which all callers pass.
  static List<int> _placesOf(_Routine routine) {
    final e = routine.element, owner = e.enclosingElement;
    final first = e is LocalFunctionElement
        ? _Routine._parametersOf(e).length - e.typeParameters.length
        : routine.hasReceiver &&
              owner is InterfaceElement &&
              owner is! ExtensionTypeElement
        ? owner.typeParameters.length
        : 0;
    return [
      for (final (i, t) in routine.canonical.types.indexed)
        if (i >= first && t.isOpen) i,
    ];
  }

  /// The function with what is known of its types.
  _Routine get view => routine.of([
    for (final (i, t) in routine.canonical.types.indexed)
      t.isOpen ? known[i] ?? t : t,
  ]);

  /// Whether the body has to be built.
  bool waits = false;
  BuiltFunction? body;
}

/// Whether one general word holds a value of [kind], whatever is known of it.
bool _isShared(_Kind? kind) =>
    kind is _Instances ||
    kind is _Functions && kind.isOpen ||
    kind == _Value.string ||
    kind == _Value.optionalString ||
    kind == _Value.nullValue ||
    kind == _Value.managed;

extension on LibraryMir {
  Declaration _request(
    _Routine routine,
    List<_Kind> kinds, [
    Declaration? origin,
  ]) {
    final limits = _limitsOf(routine), id = _instance(routine, kinds, limits);
    // A call of main in the program is not the end of it.
    final isCall = origin != null && (id == start || _lending.contains(id));
    return _enqueue(
      isCall ? Declaration(library: id.library, name: '${id.name}.called') : id,
      routine,
      kinds,
      limits,
      origin,
    );
  }

  Declaration _enqueue(
    Declaration id,
    _Routine routine,
    List<_Kind> kinds,
    List<_Kind?> limits,
    Declaration? origin,
  ) {
    if (model.sharing.isAsked) {
      _meet(routine.parameters, routine.shape, routine.types);
    }
    final known = _instances[id];
    if (known == null) {
      _count(routine);
      declarations[id] = routine.element;
      _represent(id, routine, kinds);
      _wait(
        _instances[id] = _Instance(
          id,
          routine,
          _sameKinds(kinds),
          limits,
          origin,
          isSeparate: isSeparate,
        ),
      );
      return id;
    }
    final wider = [
      for (final (i, kind) in kinds.indexed)
        _widened(known.kinds[i], kind, limits[i]),
    ];
    if (wider.indexed.any((k) => k.$2 != known.kinds[k.$1])) {
      known.kinds = wider;
      _wait(known);
    }
    if (isSeparate) return known.id;
    for (final (i, type) in knownOf(routine.types).indexed) {
      if (known.known[i] != null && known.known[i] != type) {
        known.known[i] = null;
        _wait(known);
      }
    }
    return known.id;
  }

  /// Whether the program makes an object that can be the receiver of
  /// [instance], if that is a member of a class. Other receivers than objects
  /// come from operations, and those of an extension are of any type.
  bool _isEntered(_Instance instance) {
    final _Instance(:routine, :kinds) = instance;
    final owner = routine.element.enclosingElement;
    if (!routine.hasReceiver ||
        owner is! InterfaceElement ||
        owner is ExtensionTypeElement) {
      return true;
    }
    return switch (kinds.first) {
      final _Instances kind =>
        kind.classes.any(_objects.created.contains) ||
            _objects.typed(kind).isNotEmpty,
      _ => true,
    };
  }

  /// Whether [id] was left without a body and now can be entered.
  bool _nowEntered(Declaration id) => switch (_instances[id]) {
    final instance? =>
      instance.waits && instance.body == null && _isEntered(instance),
    null => false,
  };

  /// Whether a function among [reached] has no code yet, or has code that is out
  /// of date.
  bool _lacks(Set<Declaration> reached) =>
      _idle.any(_nowEntered) || _waiting.any((i) => reached.contains(i.id));

  /// What stands for the member [id], which the code of other members calls
  /// but no object can be the receiver of.
  BuiltFunction? _neverEntered(Declaration id) {
    final instance = _instances[id];
    if (instance == null || !instance.waits) return null;
    final f = _Builder(instance.view, this, instance)
      .._begin(instance.kinds)
      .._current.end = Unreachable();
    return _packed(f._finish(id));
  }

  void _wait(_Instance instance) {
    if (instance.waits) return;
    instance.waits = true;
    _waiting.add(instance);
  }

  /// What holds for values of [a] and of [b], which one parameter takes. More
  /// than a few classes tell no more than its type, whose kind is [limit].
  /// Kinds only ever get wider here, and in finitely many steps.
  _Kind _widened(_Kind a, _Kind b, _Kind? limit) {
    if (a == b) return a;
    final joined = switch ((a, b)) {
      (final _Instances a, final _Instances b) => a.union(b),
      (_Value.nullValue, final other) ||
      (final other, _Value.nullValue) => switch (other) {
        _Instances(:final orNull) => orNull,
        _Functions(:final orNull) => orNull,
        _Value.string || _Value.optionalString => _Value.optionalString,
        _ => _Value.managed,
      },
      (
        _Value.string || _Value.optionalString,
        _Value.string || _Value.optionalString,
      ) =>
        _Value.optionalString,
      _ => limit!,
    };
    final result = switch ((joined, limit)) {
      // The objects that run the code of a class are no others than its own.
      (_Instances(types: [_, ...], :final nullable), final _Instances limit)
          when limit.isOwn =>
        nullable ? limit.orNull : limit,
      (_Instances(:final length, :final nullable), final _Instances limit)
          when length > _few =>
        nullable ? limit.orNull : limit,
      (_Instances(:final length), _) when length > _few => _Value.managed,
      _ => joined,
    };
    if (result == _Value.managed) {
      for (final kind in [a, b]) {
        if (kind is _Instances) _makeGeneral(kind);
      }
    }
    return result;
  }

  /// What the types of the parameters of [called] tell of their values, or
  /// null where a call always tells the same.
  List<_Kind?> _limitsOf(_Routine called) =>
      called.limits ??= _limits[called] ??= _madeLimits(called);

  List<_Kind?> _madeLimits(_Routine called) {
    final routine = called.canonical, e = routine.element;
    return [
      if (e is LocalFunctionElement)
        null
      else if (routine.hasReceiver)
        _receiverKind(routine),
      for (final p
          in routine.isBody ? _bodyParameters(routine) : e.formalParameters)
        _declared(routine.typeOf(p)),
    ];
  }

  /// A lane can also be an address or a closure context.
  void _represent(Declaration id, _Routine routine, List<_Kind> types) {
    bool scalar(_Kind? type) => switch (type) {
      _Value.integer || _Value.boolean || _Value.floating => true,
      _Numbers() => true,
      _Record(:final fields) => fields.every(scalar),
      _ => false,
    };
    if (types.every(scalar) && scalar(_resultOf(routine))) {
      _scalarFunctions.add(id);
    }
  }

  /// Sharing an inherited forwarder across subclasses would make its one
  /// call dispatch on the class that the caller already knows.
  bool _forwards(ExecutableElement method) {
    if (isSeparate) return false;
    if (method is! MethodElement || method.isStatic || method.body.isNone) {
      return false;
    }
    final source = method.source;
    if (source.kind(method.body) != .expressionBody) return false;
    final call = source.left(method.body);
    if (source.kind(call) != .call || source.values(call).isNotEmpty) {
      return false;
    }
    final callee = source.left(call);
    if (source.kind(callee) != .name &&
        !(source.kind(callee) == .property &&
            source.kind(source.left(callee)) == .thisExpression)) {
      return false;
    }
    final target = source.meant(callee);
    return target is MethodElement && !target.isStatic;
  }

  Declaration _instance(
    _Routine routine,
    List<_Kind> kinds,
    List<_Kind?> limits,
  ) {
    final id = routine.declaration;
    final facts = [
      for (final (i, kind) in kinds.indexed)
        if (i == 0 &&
            kind is _Instances &&
            kind.types.isEmpty &&
            kind.classes.length == 1 &&
            kind.classes.single.element != routine.element.enclosingElement &&
            _forwards(routine.element))
          kind.key
        else if (_isShared(kind) && _isShared(limits[i]))
          'object'
        else if (limits[i] == null ||
            kind is _Box ||
            _specializes(limits[i]!) &&
                kind != _Value.arguments &&
                kind != _Value.address)
          kind.key,
    ];
    return facts.isEmpty
        ? id
        : Declaration(
            library: id.library,
            name: '${id.name}<${facts.join(',')}>',
          );
  }
}

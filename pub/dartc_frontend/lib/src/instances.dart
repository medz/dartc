part of '../dartc_frontend.dart';

/// A function for values of the given [kinds]. An object goes by what holds
/// for all that calls pass there, so its body is built again when a call
/// passes one that this does not cover.
final class _Instance(
  final Declaration id,
  final _Routine routine,
  var List<_Kind> kinds,
  final List<_Kind?> limits,

  /// The instance that first asked for this one.
  final Declaration? origin,
) {
  /// Whether the body has to be built.
  bool waits = false;
  MirFunction? body;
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
    final Declaration own = (library: id.library, name: '${id.name}.called');
    final isCall = origin != null && (id == start || _lending.contains(id));
    return _enqueue(isCall ? own : id, routine, kinds, limits, origin);
  }

  Declaration _enqueue(
    Declaration id,
    _Routine routine,
    List<_Kind> kinds,
    List<_Kind?> limits,
    Declaration? origin,
  ) {
    final known = _instances[id];
    if (known == null) {
      if (_grows(routine, origin)) throw const _OutsideSlice();
      declarations[id] = routine.element;
      _represent(id, routine, kinds);
      _wait(_instances[id] = _Instance(id, routine, kinds, limits, origin));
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
    return id;
  }

  void _wait(_Instance instance) {
    if (instance.waits) return;
    instance.waits = true;
    _pending.add(instance);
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
      (_Instances(:final bounds, :final nullable), final _Instances limit)
          when bounds.length > _few =>
        nullable ? limit.orNull : limit,
      (_Instances(:final bounds), _) when bounds.length > _few =>
        _Value.managed,
      _ => joined,
    };
    if (result == _Value.managed) {
      for (final kind in [a, b]) {
        if (kind is _Instances) _makeGeneral(kind);
      }
    }
    return result;
  }

  /// What the types of the parameters of [routine] tell of their values, or
  /// null where a call always tells the same.
  List<_Kind?> _limitsOf(_Routine routine) => _limits[routine] ??= () {
    final e = routine.element;
    _Kind? own() => switch (e.enclosingElement) {
      ExtensionElement(:final extendedType) => _declared(
        routine.resolve(extendedType),
      ),
      InstanceElement(:final thisType) => _declared(routine.resolve(thisType)),
      _ => null,
    };
    return [
      if (e is LocalFunctionElement) null else if (routine.hasReceiver) own(),
      for (final p
          in routine.isBody ? _bodyParameters(routine) : e.formalParameters)
        _declared(routine.typeOf(p)),
    ];
  }();

  /// Whether [routine] comes from an instance of itself whose type arguments
  /// it holds inside larger ones. An endless chain of instances always
  /// reaches such a pair.
  bool _grows(_Routine routine, Declaration? origin) {
    if (routine.types.isEmpty) return false;
    final size = routine.types.fold(0, (n, t) => n + _typeSize(t));
    for (var from = origin; from != null;) {
      final _Instance(routine: earlier, origin: next) = _instances[from]!;
      if (earlier.element == routine.element &&
          earlier.types.fold(0, (n, t) => n + _typeSize(t)) < size &&
          earlier.types.indexed.every(
            (t) => _embeds(t.$2, routine.types[t.$1]),
          )) {
        return true;
      }
      from = next;
    }
    return false;
  }

  /// A lane can also be an address or a closure context.
  void _represent(Declaration id, _Routine routine, List<_Kind> types) {
    signatures?[id] = types.fold(0, (n, t) => n + t.lanes.length);
    bool scalar(_Kind? type) => switch (type) {
      _Value.integer || _Value.boolean || _Value.floating => true,
      _Numbers() => true,
      _Record(:final fields) => fields.every(scalar),
      _ => false,
    };
    if (types.every(scalar) && scalar(_resultOf(routine))) {
      scalarFunctions?.add(id);
    }
  }

  Declaration _instance(
    _Routine routine,
    List<_Kind> kinds,
    List<_Kind?> limits,
  ) {
    final id = routine.declaration;
    final facts = [
      for (final (i, kind) in kinds.indexed)
        if (_isShared(kind) && _isShared(limits[i]))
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
        : (library: id.library, name: '${id.name}<${facts.join(',')}>');
  }
}

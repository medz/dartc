part of '../dartc_frontend.dart';

/// Calls that can reach any class with an interface, which one function serves
/// for all of them once every class is known.
extension on _Builder {
  /// The [args] of a call that can reach any class with the interface [type].
  /// An argument is then only known by the type of its parameter there, so that
  /// one function serves all calls. Otherwise each kind of argument would need
  /// its own code in every class of the receiver.
  List<_Argument> _asDeclared(
    InterfaceType type,
    _Message message,
    List<_Argument> args,
  ) {
    final target = _promisedBy(type, message);
    if (target == null) return args;
    final parameters = _parametersFor(args, target.element.formalParameters);
    return [
      for (final (i, (:name, :value)) in args.indexed)
        (
          name: name,
          value: _asKnown(target.resolve(parameters[i]!.type), value),
        ),
    ];
  }

  /// What the interface [type] has for [message], or null for nothing. The
  /// receivers only share the shapes of their type arguments.
  _Routine? _promisedBy(InterfaceType type, _Message message) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final e = type.element.getInterfaceMember(
      from,
      name,
      isSetter: access == .setter,
    );
    if (e == null || access == .call) return null;
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement)!;
    return _Routine(e, [...owner.typeArguments, ...types]).canonical;
  }

  /// How a function that serves all calls gives a [result] where those that
  /// it calls promise one of [type]. What a caller knows of an object beyond
  /// that changes no word, and a record is an object for code that shares its
  /// type.
  _Kind _sharedResult(_Kind result, DartType? type) =>
      (_isShared(result) || result is _Record) &&
          sources._declared(type) == _Value.managed
      ? _Value.managed
      : result;

  /// [value] as no more than its [type] tells, if it is known to have that.
  /// Never says that the type is a variable, where a value is a general word.
  _Typed _asKnown(DartType type, _Typed value) {
    _showAs(type, value);
    return switch ((
      value.kind,
      type is NeverType ? _Value.managed : sources._declared(type),
    )) {
      (_Functions(isOpen: false, :final nullable), final _Functions open) =>
        _as(value, open._or(nullable: nullable)),
      (final own, _Value.managed) when _representable(own) => _as(
        value,
        _Value.managed,
      ),
      (final _Instances own, final _Instances kind)
          when sources._boundsOf(own).every((t) => _isSubtype(t, type)) &&
              (!own.nullable || model.isNullable(type)) =>
        _as(value, kind),
      _ => value,
    };
  }

  /// Leaves the choice to a function that knows every class.
  _Typed _sendLater(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    _Kind? result,
    _SuperOf? after,
  ) {
    final kind = receiver.kind as _Instances;
    if (result == null) {
      throw const _OutsideSlice();
    }
    final values = [receiver, for (final a in args) a.value];
    final given = _sharedResult(
      result,
      _promisedBy(kind.types.first, message)?.returnType,
    );
    final value = _deferFor(
      message.types,
      (types) => Declaration(
        library: 'dartc:members',
        name:
            '${kind.key}.${_messageKey(_with(message, types), args)} '
            '${given.key}${_afterKey(after)}',
      ),
      values,
      given,
      (f, words, types) {
        final own = f._with(message, types);
        final classes = f.objects.all(kind), passed = f._passed(args, words);
        if (classes.length > 4 * _few) {
          final declared = f._asDeclared(kind.types.first, own, passed);
          if (f._messageKey(own, declared) != f._messageKey(own, passed)) {
            return f._sendLater(words.first, own, declared, given, after);
          }
        }
        return f._send(
          words.first.as(_Instances(classes)),
          own,
          passed,
          f.model.voidType,
          after: after,
          held: given,
        );
      },
    );
    return _as(value, result);
  }
}

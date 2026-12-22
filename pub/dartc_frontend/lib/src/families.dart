part of '../dartc_frontend.dart';

/// Members of a receiver that can be a value of any kind. A function that is
/// built last tells the kinds apart and does for each what a receiver of that
/// kind alone would.
extension on _Builder {
  /// Runs [each] with [value] as each of the kinds that the program makes
  /// general, unless [admits] excludes that. It gives a result unless it
  /// returned on each path.
  void _perFamily(
    ValueId value,
    _Typed? Function(_Typed single) each, {
    bool Function(_Class type)? admits,
  }) {
    final tags = _tags, scalars = sources._generalScalars;
    final types = library.typeProvider;
    final tag = _define(ValueTag(value, tags));
    void on(Iterable<int> own, _Class type, _Typed Function() single) {
      if (!(admits?.call(type) ?? true)) return;
      _onTag(tag, own, () {
        try {
          if (each(single()) case final result?) _exit(result);
        } on _Abrupt {
          // This kind ends in a throw.
        }
      });
    }

    on(
      [tags.narrow, tags.wide],
      objects.core(types.stringType),
      () => .of(_Value.string, value),
    );
    for (final (own, type, kind, scalar) in [
      (tags.integer, types.intType, _Value.integer, Scalar.integer),
      (tags.floating, types.doubleType, _Value.floating, Scalar.floating),
      (tags.boolean, types.boolType, _Value.boolean, Scalar.boolean),
    ]) {
      if (!scalars.contains(scalar)) continue;
      final single = FromGeneral(value, scalar);
      on([own], objects.core(type), () => .of(kind, _define(single)));
    }
    for (final c in _covered) {
      on([c.tag], c, () => .of(c.kind, value));
    }
    for (final r in sources._records.values) {
      on([r.tag], objects.core(types.recordType), () => _unbox(value, r.kind));
    }
    final functions = _targetsOf(
      _Functions(const [], type: types.functionType),
    );
    on(
      [for (final t in functions) t.tag],
      objects.core(types.functionType),
      () => .of(_Functions(functions), value),
    );
    on([tags.none], objects.core(types.nullType), () => _null);
    _end(_zero(_result));
  }

  /// Calls the member for [message] of a value of any kind that has one.
  _Typed _sendGeneral(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    DartType result,
  ) => _amongFamilies(
    receiver,
    message,
    args,
    _declared(result),
    (f, single, args) => f._send(single, message, args, result),
    admits: (c) => c.member(message) != null,
  );

  _Typed _amongFamilies(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    _Kind? result,
    _Typed Function(_Builder f, _Typed single, List<_Argument> args) each, {
    bool Function(_Class type)? admits,
  }) {
    if (!executable || result == null) {
      throw const _OutsideSlice();
    }
    final way = admits == null ? 'dynamic' : result.key;
    return _defer(
      (
        library: 'dartc:members',
        name: 'any.$way ${_messageKey(message, args)}',
      ),
      [_toGeneral(receiver), for (final a in args) a.value],
      result,
      (f, words) {
        final given = [
          for (final (i, a) in args.indexed)
            (name: a.name, value: words[i + 1]),
        ];
        f._perFamily(
          words.first.word,
          (single) => f._as(each(f, single, given), result),
          admits: admits,
        );
        return null;
      },
    );
  }

  /// Calls what the one class of [receiver] has for [message], as a call that
  /// no static type checked.
  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14603-L14629)
  /// [Getter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15113-L15135)
  /// [Setter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15936-L15957)
  _Typed _dynamicSend(_Typed receiver, _Message message, List<_Argument> args) {
    final kind = receiver.kind;
    if (kind case _Record(nullable: false)) {
      return _recordCall(receiver, message, args) ?? _absentMember();
    }
    if (kind case _Functions(nullable: false)) {
      return _functionMember(receiver, message, args) ?? _absentMember();
    }
    final c = switch (kind) {
      _Instances(classes: [final single], types: [], nullable: false) => single,
      _ => switch (_coreType(kind)) {
        final core? => objects.core(core),
        null => null,
      },
    };
    if (c == null) {
      return _amongFamilies(
        receiver,
        message,
        args,
        _Value.managed,
        (f, single, args) => f._dynamicSend(single, message, args),
      );
    }
    final (:access, :name, library: _, :types) = message;
    final found = switch (c.member(message)) {
      final generic? when types.isEmpty => _bounded(generic),
      final other => other,
    };
    if (found != null) {
      if (access == .getter) return _dynamicRead(found, receiver);
      if (access == .setter) {
        return _access(found, receiver, args, dynamicCall: true);
      }
      if (_applies(found.routine, args)) {
        return _dynamicCall(found, receiver, args);
      }
    } else if (access == .method) {
      if (c.member(_message(.getter, name)) case final getter?) {
        return _callValue(_dynamicRead(getter, receiver), args, types);
      }
    } else if (access == .getter && c.member(_message(.method, name)) != null) {
      return _methodOf(receiver, _message(.method, name), null);
    }
    final handler = c.handler;
    if (handler == null) _absentMember();
    return _missing(handler, receiver, message, args);
  }

  /// [member] with the bound of each type parameter that got no argument.
  /// [Actual type arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13317-L13331)
  _Member _bounded(_Member member) {
    final (:routine, :field, :handler) = member;
    return (routine: _withBounds(routine), field: field, handler: handler);
  }

  _Routine _withBounds(_Routine routine) {
    final parameters = routine.element.typeParameters;
    final bounds = [
      for (final p in parameters)
        routine.resolve(p.bound ?? library.typeProvider.dynamicType),
    ];
    if (bounds.any(_isOpen)) throw const _OutsideSlice();
    return _Routine(routine.element, [...routine.types, ...bounds]);
  }

  _Typed _dynamicRead(_Member getter, _Typed receiver) =>
      receiver.kind is _Instances
      ? _access(getter, receiver, const [])
      : _property(
          receiver,
          null,
          getter.routine.element.name!,
          getter.routine.element,
        );

  /// An operator without code is an operation.
  _Typed _dynamicCall(_Member member, _Typed receiver, List<_Argument> args) {
    final method = member.routine.element as MethodElement;
    if (!method.isExternal || !method.isOperator) {
      return _access(member, receiver, args, dynamicCall: true);
    }
    final operands = _bindArguments(member.routine, args);
    if (operands.isEmpty) return _unary(method, receiver);
    final [other] = operands;
    return switch (method.name) {
      '==' => _boolean(_equality(receiver, other)),
      final op => _operate(method, op!, receiver, other),
    };
  }

  /// Calls a [value] that no static type says is a function. Only a method
  /// `call` answers, never a getter.
  /// [Function expression invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13596-L13641)
  _Typed _callValue(
    _Typed value,
    List<_Argument> args, [
    List<DartType>? types,
  ]) => _dynamicSend(value, _message(.call, 'call', types), args);
}

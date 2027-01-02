part of '../dartc_frontend.dart';

/// Members of a receiver that can be a value of any kind. A function that is
/// built last tells the kinds apart and does for each what a receiver of that
/// kind alone would. The classes of objects are one kind.
extension on _Builder {
  List<_Target> get _anyFunctions =>
      _targetsOf(_Functions(const [], type: model.functionClass));

  /// The tags of all kinds that the program makes general. A test which of
  /// them a value is can go over any other tag, so it takes few comparisons.
  Set<int> get _presentTags {
    final (:none, :integer, :boolean, :floating, :narrow, :wide) = _tags;
    return {
      ...[none, integer, boolean, floating, narrow, wide],
      for (final c in _covered()) c.tag,
      for (final box in sources._madeBoxes) box.tag,
      ...sources._openTags,
    };
  }

  /// Runs [each] with [value] as each of the kinds that the program makes
  /// general, unless [admits] excludes that, and returns what it gives. What
  /// [record] gives is for a record of any kind.
  void _perFamily(
    ValueId value,
    _Typed Function(_Typed single) each, {
    bool Function(_Class type)? admits,
    _Typed Function()? record,
    bool byLayout = false,
  }) {
    final tags = _tags, scalars = sources._scalars;
    final types = model;
    final isObject =
        admits != null &&
        ![
          types.nullType,
          types.intType,
          types.boolType,
        ].any((t) => admits(objects.core(t)));
    final tag = _define(isObject ? ClassTag(value) : ValueTag(value, tags));
    final present = _presentTags;
    void leave(_Typed Function() result) {
      try {
        _exit(result());
      } on _Abrupt {
        // This kind ends in a throw.
      }
    }

    void on(Iterable<int> own, _Class type, _Typed Function() result) {
      if (own.isEmpty || !(admits?.call(type) ?? true)) return;
      final isOwn = _matchTags(present, () => tag, own.toSet());
      _onTrue(isOwn.word, () => leave(result));
    }

    on(
      [tags.narrow, tags.wide],
      objects.core(types.stringType),
      () => each(.of(_Value.string, value)),
    );
    for (final (own, type, kind, scalar) in [
      (tags.integer, types.intType, _Value.integer, Scalar.integer),
      (tags.floating, types.doubleType, _Value.floating, Scalar.floating),
      (tags.boolean, types.boolType, _Value.boolean, Scalar.boolean),
    ]) {
      if (!scalars.contains(scalar)) continue;
      final single = FromGeneral(value, scalar);
      on([own], objects.core(type), () => each(.of(kind, _define(single))));
    }
    if (_covered(admits) case [final first, ...] && final classes) {
      final kind = _Instances(classes);
      on([for (final c in classes) c.tag], first, () => each(.of(kind, value)));
    }
    final boxes = sources._madeBoxes;
    on(
      [for (final box in boxes) box.tag],
      objects.core(types.recordClass),
      record ??
          () => _byLayout(
            tag,
            byLayout
                ? boxes._layoutsByTag
                : [for (final box in boxes) (box.tag, box)],
            (box) => each(_fieldsIn(value, box)),
          ),
    );
    final functions = _anyFunctions;
    on(
      [for (final t in functions) t.tag],
      objects.core(types.functionClass),
      () => each(.of(_Functions(functions), value)),
    );
    // Nothing but null is left.
    if (admits?.call(objects.core(types.nullType)) ?? true) {
      leave(() => each(_null));
    } else {
      _end(_zero(_result));
    }
  }

  /// Whether a call of [message] with [args], which a static type checked, can
  /// reach [member]. An override has as many type parameters and takes every
  /// argument list that what it overrides takes, so the receiver cannot be of a
  /// class whose method does not take these.
  /// [Correct member overrides](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L5806-L5831)
  bool _canBeReached(_Member member, _Message message, List<_Argument> args) {
    final method = member.routine.element;
    return message.access != .method ||
        member.field != null ||
        method is! MethodElement ||
        method.typeParameters.length == message.types.length &&
            _applies(member.routine, args);
  }

  /// Calls the member for [message] of a value of any kind that has one. If no
  /// class has a runtimeType of its own, one function gives all.
  _Typed _sendGeneral(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    DartType result,
  ) {
    final held = _declared(result);
    return _amongFamilies(
      receiver,
      message,
      args,
      held,
      (f, single, args, message) =>
          f._send(single, message, args, f.model.voidType, held: held),
      admits: (c) {
        final member = c.member(message);
        return member != null && _canBeReached(member, message, args);
      },
      whole: message.access == .getter && message.name == 'runtimeType'
          ? (f, value) =>
                f._covered().any((c) => f._ownMember(c, message) != null)
                ? null
                : f._runtimeType(value)
          : null,
    );
  }

  _Typed _amongFamilies(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    _Kind? result,
    _Typed Function(
      _Builder f,
      _Typed single,
      List<_Argument> args,
      _Message message,
    )
    each, {
    bool Function(_Class type)? admits,
    _Typed? Function(_Builder f, _Typed receiver)? whole,
  }) {
    if (result == null) {
      throw const _OutsideSlice();
    }
    final way = admits == null ? 'dynamic' : result.key;
    return _deferFor(
      message.types,
      (types) => Declaration(
        library: 'dartc:members',
        name: 'any.$way ${_messageKey(_with(message, types), args)}',
      ),
      [_toGeneral(receiver), for (final a in args) a.value],
      result,
      (f, words, types) {
        if (whole?.call(f, words.first) case final all?) return all;
        final given = f._passed(args, words), own = f._with(message, types);
        f._perFamily(
          words.first.word,
          (single) => f._as(each(f, single, given, own), result),
          admits: admits,
          byLayout: message.access == .getter && message.name == 'hashCode',
        );
        return null;
      },
    );
  }

  /// Calls what the one class of [receiver] has for [message], as a call that
  /// no static type checked.
  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L14605-L14631)
  /// [Getter lookup](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15115-L15137)
  /// [Setter lookup](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15938-L15959)
  _Typed _dynamicSend(_Typed receiver, _Message message, List<_Argument> args) {
    receiver = _outOfAddress(receiver);
    final kind = receiver.kind;
    if (kind case _Record(nullable: false)) {
      return _recordCall(receiver, message, args) ?? _absentMember();
    }
    if (kind case _Functions(nullable: false)) {
      return _functionMember(receiver, message, args) ?? _absentMember();
    }
    if (kind case _Instances(:final classes, types: [], nullable: false)) {
      return _dynamicObject(classes, receiver, message, args);
    }
    if (_coreType(kind) case final core?) {
      return _dynamicMember([objects.core(core)], receiver, message, args);
    }
    return _amongFamilies(
      receiver,
      message,
      args,
      _Value.managed,
      (f, single, args, message) => f._dynamicSend(single, message, args),
    );
  }

  /// What [c] has for a [message] that no static type checked. One that takes
  /// another number of type arguments than it gives does not answer it. The
  /// libraries never let a hidden value out, so a member that takes or gives one
  /// is not there.
  /// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13332-L13371)
  _Member? _openMember(_Class c, _Message message) {
    final member = c.member(message, own: sources._enteredArguments(c));
    if (member == null) return null;
    final element = member.routine.element, given = message.types.length;
    if (given != 0 && given != element.typeParameters.length) return null;
    final types = [
      element.returnType,
      ...element.formalParameters.map((p) => p.type),
    ];
    return types.any((t) => t is InterfaceType && _isPrimitive(t.element))
        ? null
        : member;
  }

  /// Neighbours among [classes] that answer [message] with the same members
  /// share the call.
  _Typed _dynamicObject(
    List<_Class> classes,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
  ) {
    final (:access, :name, library: _, types: _, isOwn: _) = message;
    (_Member?, _Member?, _Member?, _Routine?) answer(_Class c) => (
      _openMember(c, message),
      access == .setter ? null : _openMember(c, _message(.getter, name)),
      access == .setter ? null : _openMember(c, _message(.method, name)),
      c.handler,
    );
    return _selectByTag(
      [for (final c in classes) (c.tag, answer(c))],
      () => _define(ClassTag(receiver.word)),
      (answer, from, to) {
        final own = classes.sublist(from, to);
        final self = receiver.as(_Instances(own));
        return _dynamicMember(own, self, message, args);
      },
    );
  }

  /// Calls what [classes] have for [message]. Every class that [receiver] can
  /// have answers in the same way.
  _Typed _dynamicMember(
    List<_Class> classes,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
  ) {
    final (:access, :name, library: _, :types, isOwn: _) = message;
    final c = classes.first;
    _Member? found(_Class c) => switch (_openMember(c, message)) {
      final generic? when types.isEmpty => _bounded(generic),
      final other => other,
    };
    if (found(c) case final member?) {
      if (access != .method && access != .call ||
          _applies(member.routine, args)) {
        return _among(classes, [for (final c in classes) found(c)!], receiver, (
          member,
        ) {
          if (access == .getter) return _dynamicRead(member, receiver);
          if (access == .setter) {
            return _access(member, receiver, args, dynamicCall: true);
          }
          _bounding(member.routine);
          return _dynamicCall(member, receiver, args);
        });
      }
    } else if (access == .method) {
      final read = _message(.getter, name);
      if (_openMember(c, read) != null) {
        return _callValue(
          _among(
            classes,
            [for (final c in classes) _openMember(c, read)!],
            receiver,
            (getter) => _dynamicRead(getter, receiver),
          ),
          args,
          types,
        );
      }
    } else if (access == .getter &&
        _openMember(c, _message(.method, name)) != null) {
      return _methodOf(receiver, _message(.method, name), null);
    }
    final handler = c.handler;
    if (handler == null) _absentMember();
    return _missing(handler, receiver, message, args);
  }

  /// [member] with the bound of each type parameter that got no argument.
  /// [Actual type arguments](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13319-L13333)
  _Member _bounded(_Member member) {
    final _Member(:routine, :field, :handler) = member;
    return _Member(_withBounds(routine), field: field, handler: handler);
  }

  _Routine _withBounds(_Routine routine) {
    if (routine.ownParameters.isEmpty) return routine;
    final bounds = boundsOf(routine.alias ?? routine.element);
    return routine.instantiate([for (final b in bounds) routine.resolve(b)]);
  }

  _Typed _dynamicRead(_Member getter, _Typed receiver) =>
      receiver.kind is _Instances
      ? _access(getter, receiver, const [])
      : _property(
          receiver,
          null,
          getter.routine.element.name,
          getter.routine.element,
        );

  /// An operator without code is an operation. No static type says that its
  /// operand has the right one, and only == takes null.
  _Typed _dynamicCall(_Member member, _Typed receiver, List<_Argument> args) {
    final method = member.routine.element as MethodElement;
    if (!method.isExternal || !method.isOperator) {
      return _access(member, receiver, args, dynamicCall: true);
    }
    final operands = _bindArguments(
      member.routine,
      args,
      dynamicCall: method.name != '==',
    );
    if (operands.isEmpty) return _unary(method, receiver);
    final [other] = operands;
    return switch (method.name) {
      '==' => _boolean(_equality(receiver, other)),
      final op => _operate(method, op, receiver, other),
    };
  }

  /// Calls a [value] that no static type says is a function. Only a method
  /// `call` answers, never a getter.
  /// [Function expression invocation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13598-L13643)
  _Typed _callValue(
    _Typed value,
    List<_Argument> args, [
    List<DartType>? types,
  ]) => _dynamicSend(value, _message(.call, 'call', types), args);
}

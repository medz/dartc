part of '../dartc_frontend.dart';

/// Members of the program's own classes.
extension on _Builder {
  _Typed _invocation(MethodInvocation node) {
    final target = _targetOf(node), resolved = node.methodName.element;
    if (node.isNullAware && _canBeAbsent(target)) {
      throw const _OutsideSlice();
    }
    switch (resolved) {
      case LocalFunctionElement():
        return _callFunction(
          _functionValue(node.methodName),
          _arguments(node.argumentList),
          node.staticType!,
          types: node.typeArgumentTypes ?? const [],
        );
      case final TopLevelFunctionElement function when _loadsLibrary(function):
        final import = _deferredImport(_prefixIn(target) as PrefixElement);
        return _callMember(_importMethod(function.name!), import, const []);
      case final TopLevelFunctionElement function:
        _checkLoaded(target);
        return _call(function, node.argumentList, node.typeArgumentTypes);
      case MethodElement(isStatic: true) && final method:
        _checkLoaded(target);
        return _isApply(method)
            ? _apply(node)
            : _call(method, node.argumentList, node.typeArgumentTypes);
    }
    final receiver = _receiver(target);
    if (resolved case final MethodElement method when _isExtension(method)) {
      return _extensionCall(
        method,
        receiver,
        _arguments(node.argumentList),
        source: target,
        types: node.typeArgumentTypes,
      );
    }
    if (receiver.kind case final _Storage kind) {
      return _storageCall(kind, receiver.word, node.methodName.name, [
        for (final a in _arguments(node.argumentList)) a.value,
      ]);
    }
    if (receiver.kind case final _Suspended kind) {
      final [passed] = _arguments(node.argumentList);
      return _resume(kind, receiver.word, passed.value);
    }
    if (receiver.kind is _Memory) {
      return _memoryCall(receiver, node.methodName.name, [
        for (final a in _arguments(node.argumentList)) a.value,
      ]);
    }
    if (resolved?.library?.isInSdk ?? true) {
      if (_builtInCall(receiver, node) case final value?) return value;
    }
    if (resolved != null &&
        (resolved is! MethodElement || !_instanceMember(resolved))) {
      throw const _OutsideSlice();
    }
    if (node.methodName.name == 'toString' &&
        node.argumentList.arguments.isEmpty &&
        target is! SuperExpression &&
        _representable(receiver.kind)) {
      return _stringOf(receiver);
    }
    return resolved == null && target != null
        ? _dynamicMethod(receiver, node)
        : _method(receiver, node);
  }

  /// A method that the libraries of the language declare, by the family of
  /// its receiver.
  _Typed? _builtInCall(_Typed receiver, MethodInvocation node) {
    final name = node.methodName.name, list = node.argumentList;
    switch (receiver.kind) {
      case _Functions() when name == 'call':
        final type = _targetOf(node)!.staticType!;
        return _callFunction(
          receiver,
          _arguments(list),
          node.staticType!,
          types: node.typeArgumentTypes ?? const [],
          dynamicCall: type is! FunctionType,
        );
      case _Instances(classes: [final cls], nullable: false)
          when cls == objects.own('StringBuffer', const []):
        return _append(receiver, node);
      default:
        return null;
    }
  }

  _Typed _method(_Typed receiver, MethodInvocation call) {
    final resolved = call.methodName.element, name = call.methodName.name;
    final args = _arguments(call.argumentList);
    if (resolved == null) throw const _OutsideSlice();
    final result = switch (call.staticInvokeType) {
      FunctionType(:final returnType) => returnType,
      _ => library.typeProvider.dynamicType,
    };
    return _send(
      receiver,
      _message(.method, name, call.typeArgumentTypes),
      args,
      switch (resolved.baseElement) {
        final ExecutableElement base => _seen(
          receiver,
          result,
          base,
          substitute(
            base.returnType,
            base.typeParameters,
            call.typeArgumentTypes ?? const [],
          ),
        ),
        _ => result,
      },
      after: _after(call.target),
    );
  }

  _Message _message(_Access access, String name, [List<DartType>? types]) => (
    access: access,
    name: name,
    library: library,
    types: [for (final t in types ?? const <DartType>[]) scope.resolve(t)],
    isOwn: false,
  );

  /// The class after which a call with [receiver] looks for its member, or
  /// null for any but a super call.
  _SuperOf? _after(Expression? receiver) => receiver is SuperExpression
      ? (
          element: _rootOf(element).enclosingElement as InterfaceElement,
          nth: routine.nth,
        )
      : null;

  String _afterKey(_SuperOf? after) => after == null
      ? ''
      : ' after ${after.element.library.uri} ${after.element.name} ${after.nth}';

  /// Calls the member that the class of [receiver] has for [message], which
  /// gives a value of the type [result], held as [held] if given.
  _Typed _send(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    DartType result, {
    _SuperOf? after,
    _Kind? held,
  }) {
    final isOwn = message.isOwn || _isThis(receiver);
    message = _with(message, message.types, isOwn: isOwn);
    final value = _sent(receiver, message, args, result, after, held);
    return result is VoidType ? value : _refined(value, result);
  }

  _Typed _sent(
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    DartType result,
    _SuperOf? after,
    _Kind? held,
  ) {
    final kind = receiver.kind;
    if (kind case _Record(nullable: false)) {
      return _recordCall(receiver, message, args) ??
          (throw const _OutsideSlice());
    }
    if (kind case _Functions(nullable: false)) {
      return _functionMember(receiver, message, args) ??
          (throw const _OutsideSlice());
    }
    if (kind != _Value.nullValue && _isNull(receiver) != null) {
      return _sendGeneral(receiver, message, args, result);
    }
    if (kind is _Instances && kind.types.isNotEmpty) {
      return _sendLater(receiver, message, args, _declared(result), after);
    }
    final self = after == null ? receiver : _extending(receiver, after);
    _Member lookup(_Class c) =>
        c.member(message, after: after, own: sources._argumentsOf(c)) ??
        (throw const _OutsideSlice());
    if (self.kind case final _Instances kind) {
      final field = args.isEmpty ? _sameField(kind.classes, lookup) : null;
      if (field != null) {
        return _as(_readField(self.word, field), held ?? field.kind);
      }
      if (held ?? _declared(result) case final result?) {
        final targets = [for (final c in kind.classes) (c.tag, lookup(c))];
        if (_needsTable(targets)) {
          return _callSelected(
            targets,
            message.types,
            (types) => (
              library: 'dartc:members',
              name:
                  '${kind.key}.${_messageKey(_with(message, types), args)}'
                  '${_afterKey(after)}',
            ),
            [self, for (final a in args) a.value],
            result,
            (f, member, words, types) => f._send(
              words.first.as(
                _Instances([
                  for (final c in kind.classes)
                    if (lookup(c) == member) c,
                ]),
              ),
              _with(message, types),
              _passed(args, words),
              library.typeProvider.voidType,
              after: after,
              held: result,
            ),
          );
        }
      }
    }
    return _dispatch(self, lookup, (member, self) {
      _bounding(member.routine);
      final value = _access(member, self, args, isOwn: message.isOwn);
      return held == null ? value : _as(value, held);
    });
  }

  /// [message] with other [types].
  _Message _with(_Message message, List<DartType> types, {bool? isOwn}) => (
    access: message.access,
    name: message.name,
    library: message.library,
    types: types,
    isOwn: isOwn ?? message.isOwn,
  );

  /// `this` in the code of [owner], which only classes that extend it or mix
  /// it in run.
  _Typed _extending(_Typed self, _SuperOf owner) {
    final kind = self.kind as _Instances;
    return self.as(
      _Instances([
        for (final c in kind.classes)
          if (c.layers.any(
            (l) => (element: l.type.element, nth: l.nth) == owner,
          ))
            c,
      ]),
    );
  }

  /// What tells a call with [message] and [args] from others.
  String _messageKey(_Message message, List<_Argument> args) {
    final (:access, :name, library: from, :types, :isOwn) = message;
    final private = name.startsWith('_') ? '${from.uri} ' : '';
    final given = args.map((a) => '${a.name ?? ''}:${a.value.kind.key}');
    final own = isOwn && args.isNotEmpty ? 'own ' : '';
    return '$own${access.name} $private$name[${types.map(_typeKey).join(',')}]'
        '(${given.join(',')})';
  }

  /// The [args] where a function has the receiver and them as [words].
  List<_Argument> _passed(List<_Argument> args, List<_Typed> words) => [
    for (final (i, a) in args.indexed) (name: a.name, value: words[i + 1]),
  ];

  /// The [args] of a call that can reach any class with the interface [type].
  /// An argument is then only known by the type of its parameter there, so that
  /// one function serves all calls. Otherwise each kind of argument would need
  /// its own code in every class of the receiver.
  List<_Argument> _asDeclared(
    InterfaceType type,
    _Message message,
    List<_Argument> args,
  ) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final e = type.element.getInterfaceMember(
      .forLibrary(from, access == .setter ? '$name=' : name),
    );
    if (e == null || access == .call) return args;
    final owner = type.asInstanceOf(
      e.baseElement.enclosingElement as InterfaceElement,
    )!;
    // The receivers only share the shapes of their type arguments.
    final target = _Routine(e.baseElement, [
      ...owner.typeArguments,
      ...types,
    ]).canonical;
    final parameters = _parametersFor(args, e.baseElement.formalParameters);
    return [
      for (final (i, (:name, :value)) in args.indexed)
        (name: name, value: _asKnown(target.typeOf(parameters[i]), value)),
    ];
  }

  /// [value] as no more than its [type] tells, if it is known to have that.
  /// Never says that the type is a variable, where a value is a general word.
  _Typed _asKnown(DartType type, _Typed value) => switch ((
    value.kind,
    type is NeverType ? _Value.managed : sources._declared(type),
  )) {
    (_Functions(isOpen: false, :final nullable), final _Functions open) => _as(
      value,
      open._or(nullable: nullable),
    ),
    (final own, _Value.managed) when _representable(own) => _as(
      value,
      _Value.managed,
    ),
    (final _Instances own, final _Instances kind)
        when sources._boundsOf(own).every((t) => _isSubtype(t, type)) &&
            (!own.nullable || library.typeSystem.isNullable(type)) =>
      _as(value, kind),
    _ => value,
  };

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
    return _deferFor(
      message.types,
      (types) => (
        library: 'dartc:members',
        name:
            '${kind.key}.${_messageKey(_with(message, types), args)} '
            '${result.key}${_afterKey(after)}',
      ),
      values,
      result,
      (f, words, types) {
        final own = _with(message, types);
        final classes = f.objects.all(kind), given = f._passed(args, words);
        if (classes.length > 4 * _few) {
          final declared = f._asDeclared(kind.types.first, own, given);
          if (f._messageKey(own, declared) != f._messageKey(own, given)) {
            return f._sendLater(words.first, own, declared, result, after);
          }
        }
        return f._send(
          words.first.as(_Instances(classes)),
          own,
          given,
          f.library.typeProvider.voidType,
          after: after,
          held: result,
        );
      },
    );
  }

  _Typed _callMember(
    _Routine target,
    _Typed receiver,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool isOwn = false,
  }) {
    final values = [receiver, for (final a in args) a.value];
    if (_isExternal(target.element)) {
      if (_Observer.of(target.element.enclosingElement) != null) {
        return _observing(target, values);
      }
      final owner = target.element.enclosingElement;
      if (owner is InterfaceElement && _isCompound(owner)) {
        return _compoundMember(target, values);
      }
    }
    if (target.element.isExternal &&
        (target.library.isInSdk || _isPrimitive(target.element))) {
      return _primitive(target.element.name!, values);
    }
    if (!sources._supports(target)) throw const _OutsideSlice();
    return _staticCall(target, [
      receiver,
      ..._bindArguments(target, args, dynamicCall: dynamicCall, isOwn: isOwn),
    ]);
  }

  _Argument _argument(Argument a) => (
    name: a is NamedArgument ? a.name.lexeme : null,
    value: _operand(a.argumentExpression, a.correspondingParameter),
  );

  /// The value of [node], which the parameter [p] takes. If it is dynamic, only
  /// a check tells that it has the type of that.
  _Typed _operand(Expression node, FormalParameterElement? p) =>
      p != null && node.staticType is DynamicType
      ? _evaluated(node, p.type)
      : _expression(node);

  List<_Argument> _arguments(ArgumentList list) => [
    for (final a in list.arguments) _argument(a),
  ];

  /// Class-tag tests partition receivers without repeating argument effects.
  _Typed _dispatch(
    _Typed receiver,
    _Member Function(_Class) lookup,
    _Typed Function(_Member target, _Typed self) emit,
  ) {
    final kind = receiver.kind;
    if (kind case final _Numbers numbers when !numbers.none) {
      return _perNumber(
        receiver,
        numbers,
        (single) => _dispatch(single, lookup, emit),
      );
    }
    if (_coreType(kind) case final core?) {
      return emit(lookup(objects.core(core)), receiver);
    }
    // A null receiver reached through dynamic needs noSuchMethod.
    if (kind is! _Instances || kind.nullable || kind.types.isNotEmpty) {
      throw const _OutsideSlice();
    }
    final classes = kind.classes;
    if (classes.isEmpty) _unreachable();
    return _selectByTag(
      [for (final c in classes) (c.tag, lookup(c))],
      () => _define(ClassTag(receiver.word)),
      (_, from, to) {
        final own = classes.sublist(from, to);
        final self = receiver.as(_Instances(own));
        return _among(own, lookup, self, (member) => emit(member, self));
      },
    );
  }

  /// Runs [emit] with the member that [lookup] finds in each of [classes],
  /// which have the same code for it. It names the type arguments that the
  /// receiver [self] has.
  _Typed _among(
    List<_Class> classes,
    _Member Function(_Class) lookup,
    _Typed self,
    _Typed Function(_Member member) emit,
  ) {
    final first = lookup(classes.first), e = first.routine.element;
    final owner = e.enclosingElement;
    if (owner is! InterfaceElement || owner.typeParameters.isEmpty) {
      return emit(first);
    }
    final count = owner.typeParameters.length;
    _Typed run(List<DartType> own) => emit((
      routine: first.routine.of([...own, ...first.routine.types.skip(count)]),
      field: first.field,
      handler: first.handler,
    ));
    final known =
        _argumentsOfThis(self, owner) ??
        switch (self.made) {
          final made? => made.asInstanceOf(owner)!.typeArguments,
          null => null,
        };
    if (known != null) return run(known);
    if (classes case [final cls]) {
      return _viewing(cls, self.word, () => emit(first));
    }
    final own = first.routine.types.take(count).toList();
    bool isSame(_Class c) =>
        lookup(c).routine.types.indexed.take(count).every((t) {
          return t.$2 == own[t.$1];
        });
    if (!own.any(_isOpen) && classes.every(isSame)) return emit(first);
    return _viewingAs(
      owner,
      self,
      () => run([
        for (final (i, t) in first.routine.shape.take(count).indexed)
          t == someType ? owner.typeParameters[i].held.type : t,
      ]),
    );
  }

  /// Whether [self] is `this` in code of its class.
  bool _isThis(_Typed self) => switch (_rootOf(element).enclosingElement) {
    ExtensionTypeElement() => false,
    InterfaceElement() => self.kind is _Instances && _this?.word == self.word,
    _ => false,
  };

  /// The arguments of `this` as an [owner] in its own code, or null if [self]
  /// is another object or the source does not tell them.
  List<DartType>? _argumentsOfThis(_Typed self, InterfaceElement owner) {
    if (!_isThis(self)) return null;
    final around = _rootOf(element).enclosingElement as InterfaceElement;
    final type = scope.resolve(around.thisType) as InterfaceType;
    return type.asInstanceOf(owner)?.typeArguments;
  }

  /// Selects among [cases] by tag. An [arm] is for all neighbours that share
  /// an answer, from one place up to another. Only a split needs the tag.
  _Typed _selectByTag<T>(
    List<(int tag, T answer)> cases,
    ValueId Function() readTag,
    _Typed Function(T answer, int from, int to) arm,
  ) {
    final starts = [
      for (final (i, (_, answer)) in cases.indexed)
        if (i == 0 || cases[i - 1].$2 != answer) i,
      cases.length,
    ];
    ValueId? tag;
    _Typed select(int lo, int hi) {
      final from = starts[lo];
      if (hi == lo + 1) return arm(cases[from].$2, from, starts[hi]);
      final mid = (lo + hi) ~/ 2;
      final test = _define(
        IntLess(tag ??= readTag(), _literal(cases[starts[mid]].$1)),
      );
      return _choose(test, () => select(lo, mid), () => select(mid, hi));
    }

    return select(0, starts.length - 1);
  }

  /// Reads the member that [resolved] names, or writes [value] to it.
  _Typed _field(
    _Typed receiver,
    Expression? source,
    PropertyAccessorElement resolved, [
    _Typed? value,
  ]) => _send(
    receiver,
    _message(value == null ? .getter : .setter, resolved.name!),
    [if (value != null) (name: null, value: value)],
    _seen(
      receiver,
      resolved.returnType,
      resolved.baseElement,
      resolved.baseElement.returnType,
    ),
    after: _after(source),
  );

  _Typed _access(
    _Member member,
    _Typed self,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool isOwn = false,
  }) {
    final (:routine, :field, :handler) = member;
    if (handler != null) {
      return _forward(handler, routine, self, args, dynamicCall: dynamicCall);
    }
    if (routine.element case ExecutableElement(
      :final name,
      enclosingElement: ClassElement(isDartCoreObject: true),
    )) {
      if (name == 'hashCode') {
        return _integer(_define(IdentityHash(self.word)));
      }
      if (name == '==') return _sameObject(self, args.single.value);
      if (name == 'toString') return _objectText(self);
    }
    if (field != null) _connect(routine.element);
    if (field == null || field.kind is _Late) {
      return _callMember(
        routine,
        self,
        args,
        dynamicCall: dynamicCall,
        isOwn: isOwn,
      );
    }
    if (args.isEmpty) {
      return _readField(self.word, field).created(sources._creationIn(routine));
    }
    final p = routine.element.formalParameters.single;
    final value = _argumentFor(
      p,
      routine.typeOf(p),
      args.single.value,
      isOpen: false,
      checks: dynamicCall,
      isOwn: isOwn,
    );
    _writeField(self.word, field, value);
    return _null;
  }

  /// Whether [other] is the object [self]. No other kind of value is.
  _Typed _sameObject(_Typed self, _Typed other) =>
      other.kind is _Instances || other.kind == _Value.managed
      ? _boolean(_define(WordEquals(self.word, other.word)))
      : _flag(false);
}

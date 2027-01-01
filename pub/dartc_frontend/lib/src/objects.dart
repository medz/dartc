part of '../dartc_frontend.dart';

/// Members of the program's own classes.
extension on _Builder {
  _Typed _invocation(Node node, Node callee) {
    final kind = source.kind(callee);
    final hasName = switch (kind) {
      .name || .property || .nullProperty || .shorthand => true,
      _ => false,
    };
    final resolved = hasName ? source.meant(callee) : null;
    final meaning = source.body.meaning(callee).kind;
    final isMethod =
        resolved is LocalFunctionElement ||
        resolved is TopLevelFunctionElement ||
        resolved is MethodElement ||
        meaning == .dynamicMember ||
        meaning == .call;
    if (!hasName) return _applied(node, callee);
    final (target, name) = _selection(callee);
    if (_deferredPrefix(target) case final prefix?
        when resolved == null && meaning == .none) {
      final import = _deferredImport(prefix);
      return _callMember(_importMethod('loadLibrary'), import, const []);
    }
    if (!isMethod) return _applied(node, callee);
    if (kind == .nullProperty && _canBeAbsent(target!)) {
      throw const _OutsideSlice();
    }
    if (_knownCall(node, callee, target, resolved) case final value?) {
      return value;
    }
    final receiver = _receiver(target);
    if (resolved case final MethodElement method when _isExtension(method)) {
      return _extensionCall(
        method,
        receiver,
        _arguments(node),
        target: target,
        types: source.arguments(node),
      );
    }
    if (receiver.kind case final _Storage kind) {
      return _storageCall(kind, receiver.word, name, [
        for (final a in _arguments(node)) a.value,
      ]);
    }
    if (receiver.kind is _Suspended) {
      final [passed] = _arguments(node);
      final types = _receiverType(target!) as InterfaceType;
      return _resume(receiver, passed.value, types.typeArguments);
    }
    if (receiver.kind is _Memory) {
      return _memoryCall(receiver, name, [
        for (final a in _arguments(node)) a.value,
      ]);
    }
    if (resolved?.library.isInSdk ?? true) {
      if (_builtInCall(receiver, node, target, name) case final value?) {
        return value;
      }
    }
    if (resolved != null &&
        (resolved is! MethodElement || !_instanceMember(resolved))) {
      throw const _OutsideSlice();
    }
    if (name == 'toString' || name == 'join') {
      _showParts(receiver, target ?? .none);
    }
    if (name == 'toString' &&
        source.values(node).isEmpty &&
        (target == null || source.kind(target) != .superExpression) &&
        _representable(receiver.kind)) {
      return _stringOf(receiver);
    }
    return resolved == null
        ? _dynamicMethod(receiver, node, name)
        : _method(receiver, node, callee, target, resolved as MethodElement);
  }

  /// The call [node] of a function that needs no receiver, or null for others.
  _Typed? _knownCall(Node node, Node callee, Node? target, Element? resolved) {
    final types = source.arguments(node);
    switch (resolved) {
      case LocalFunctionElement():
        return _callFunction(
          _functionValue(callee, null, resolved),
          _arguments(node),
          source.type(node),
          types: types,
        );
      case final TopLevelFunctionElement function:
        _checkLoaded(target);
        return _call(function, node, types);
      case MethodElement(isStatic: true) && final method:
        _checkLoaded(target);
        return _isApply(method)
            ? _apply(method, source.values(node))
            : _call(method, node, types);
      default:
        return null;
    }
  }

  /// A method that the libraries of the language declare, by the family of
  /// its receiver.
  _Typed? _builtInCall(_Typed receiver, Node node, Node? target, String name) {
    switch (receiver.kind) {
      case _Functions() when name == 'call':
        return _callFunction(
          receiver,
          _arguments(node),
          source.type(node),
          types: source.arguments(node),
          dynamicCall: _typeOf(target!) is! FunctionType,
        );
      case _Instances(classes: [final cls], types: [], nullable: false)
          when cls == objects.own('StringBuffer', const []):
        return _append(receiver, node, name);
      default:
        return null;
    }
  }

  _Typed _method(
    _Typed receiver,
    Node call,
    Node callee,
    Node? target,
    MethodElement method,
  ) {
    final args = _arguments(call), types = source.arguments(call);
    final name = method.name;
    var result = switch (source.type(callee)) {
      final FunctionType type => type.instantiate(types).returnType,
      _ => model.dynamicType,
    };
    // `remainder` and `clamp` on numbers declare `num`, and the type of the
    // call can be narrower, without the null of a short circuit.
    // [Method invocations](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L14468-L14474)
    if ((name == 'remainder' || name == 'clamp') && result == model.numType) {
      result = model.promoteToNonNull(source.type(call));
    }
    return _sendTo(
      method,
      receiver,
      _message(.method, name, types),
      args,
      result,
      substitute(method.returnType, method.typeParameters, types),
      target: target,
      name: callee,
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
  _SuperOf? _after(Node? receiver) =>
      receiver != null && source.kind(receiver) == .superExpression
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
    // An expression has a static type, which can hide what `this` has. Only
    // ask where the answer matters, as the code is built again if it changes.
    bool isOwn() =>
        message.isOwn ||
        receiver.type == null && _isThis(receiver) ||
        _isProven(receiver, message, args);
    _Message told() => _with(message, message.types, isOwn: isOwn());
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
      return _sendGeneral(receiver, told(), args, result);
    }
    if (kind is _Instances && kind.types.isNotEmpty) {
      return _sendLater(receiver, told(), args, _declared(result), after);
    }
    final self = after == null ? receiver : _extending(receiver, after);
    _Member lookup(_Class c) =>
        c.member(message, after: after, own: sources._enteredArguments(c)) ??
        (throw const _OutsideSlice());
    _Typed run(_Member member, _Typed self) {
      _bounding(member.routine);
      final value = _access(member, self, args, isOwn: isOwn);
      return held == null ? value : _as(value, held);
    }

    final own = self.kind;
    if (own is! _Instances) return _dispatch(self, lookup, run);
    final members = [for (final c in own.classes) lookup(c)];
    final field = args.isEmpty ? _sameField(members) : null;
    if (field != null) {
      final value = _readField(self.word, field);
      return _as(
        value,
        held ?? (field.kind is _Lanes ? value.kind : field.kind),
      );
    }
    // Each class keeps the values of its own type argument in its own way.
    final kinds = {for (final m in members) m.field?.kind};
    if (kinds.length > 1 && kinds.any((k) => k is _Storage)) {
      held ??= _declared(result);
    }
    if (held ?? _declared(result) case final result?) {
      final targets = [
        for (final (i, c) in own.classes.indexed) (c.tag, members[i]),
      ];
      if (_needsTable(targets)) {
        final owners = <_Member, List<_Class>>{};
        for (final (i, c) in own.classes.indexed) {
          (owners[members[i]] ??= []).add(c);
        }
        return _sendSelected(
          self,
          told(),
          args,
          [for (final classes in owners.values) _Instances(classes)],
          result,
          after,
        );
      }
    }
    return _dispatchTo(members, self, run);
  }

  /// Sends [message] through a table to one of [owners], of which each has a
  /// member of its own for it.
  _Typed _sendSelected(
    _Typed self,
    _Message message,
    List<_Argument> args,
    List<_Instances> owners,
    _Kind result,
    _SuperOf? after,
  ) => _callSelected(
    [
      for (final own in owners)
        for (final c in own.classes) (c.tag, own),
    ]..sort((a, b) => a.$1.compareTo(b.$1)),
    message.types,
    (types) => Declaration(
      library: 'dartc:members',
      name: '${_messageKey(_with(message, types), args)}${_afterKey(after)}',
    ),
    [self, for (final a in args) a.value],
    result,
    (f, own, words, types) => f._send(
      words.first.as(own),
      f._with(message, types),
      f._passed(args, words),
      f.model.voidType,
      after: after,
      held: result,
    ),
  );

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
    return '$own${access.name} $private$name[${types.map((t) => t.key).join(',')}]'
        '(${given.join(',')})';
  }

  /// The [args] where a function has the receiver and them as [words].
  List<_Argument> _passed(List<_Argument> args, List<_Typed> words) => [
    for (final (i, a) in args.indexed) (name: a.name, value: words[i + 1]),
  ];

  _Typed _callMember(
    _Routine target,
    _Typed receiver,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool Function()? isOwn,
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
      return _primitive(target.element.name, values);
    }
    if (!sources._supports(target)) throw const _OutsideSlice();
    return _staticCall(target, [
      receiver,
      ..._bindArguments(target, args, dynamicCall: dynamicCall, isOwn: isOwn),
    ]);
  }

  _Argument _argument(Node node) {
    final (name, value) = source.named(node);
    return (name: name, value: _operand(value));
  }

  /// The value of [node], which a parameter takes. If it is dynamic, only a
  /// check tells that it has the type of that.
  _Typed _operand(Node node) =>
      source.isCoerced(node) && source.type(node) is DynamicType
      ? _evaluated(node, source.coerced(node))
      : _expression(node);

  /// The arguments of the call [node].
  List<_Argument> _arguments(Node node) => [
    for (final argument in source.values(node)) _argument(argument),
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
    if (kind is! _Instances) throw const _OutsideSlice();
    return _dispatchTo(
      [for (final c in kind.classes) lookup(c)],
      receiver,
      emit,
    );
  }

  /// Runs [emit] for the one of [members] that the class of the object
  /// [receiver] has. They are in the order of the classes.
  _Typed _dispatchTo(
    List<_Member> members,
    _Typed receiver,
    _Typed Function(_Member target, _Typed self) emit,
  ) {
    final _Instances(:classes, :types, :nullable) = receiver.kind as _Instances;
    // A null receiver reached through dynamic needs noSuchMethod.
    if (nullable || types.isNotEmpty) throw const _OutsideSlice();
    return _selectByTag(
      [for (final (i, c) in classes.indexed) (c.tag, members[i])],
      () => _define(ClassTag(receiver.word, usual: objects.usual(classes))),
      (_, from, to) {
        final own = classes.sublist(from, to);
        final self = receiver.as(_Instances(own));
        return _among(
          own,
          members.sublist(from, to),
          self,
          (member) => emit(member, self),
        );
      },
    );
  }

  /// Runs [emit] with the member that [classes] have as their [members], which
  /// have the same code. It names the type arguments that the receiver [self]
  /// has.
  _Typed _among(
    List<_Class> classes,
    List<_Member> members,
    _Typed self,
    _Typed Function(_Member member) emit,
  ) {
    final first = members.first, e = first.routine.element;
    final owner = e.enclosingElement;
    if (owner is! InterfaceElement || owner.typeParameters.isEmpty) {
      return emit(first);
    }
    final count = owner.typeParameters.length;
    _Typed run(List<DartType> own) => emit(
      _Member(
        first.routine.of([...own, ...first.routine.types.skip(count)]),
        field: first.field,
        handler: first.handler,
      ),
    );
    final known =
        _argumentsOfThis(self, owner) ??
        switch (self.made) {
          final made? => made.asInstanceOf(owner)!.typeArguments,
          null => null,
        };
    if (known != null) return run(known);
    if (classes case [final cls]) {
      return _entering(cls, self.word, () => emit(first));
    }
    final own = first.routine.types.take(count).toList();
    bool isSame(_Member m) => m.routine.types.indexed.take(count).every((t) {
      return t.$2 == own[t.$1];
    });
    if (!own.any((t) => t.isOpen) && members.every(isSame)) return emit(first);
    return _enteringAs(
      owner,
      self,
      () => run([
        for (final (i, t) in first.routine.shape.take(count).indexed)
          t.isSome ? owner.typeParameters[i].entered.type : t,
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

  /// Selects among [cases] by tag, in whose order they are. An [arm] is for all neighbours that share
  /// an answer, from one place up to another. Only a split needs the tag, and
  /// without a case there is no object.
  _Typed _selectByTag<T>(
    List<(int tag, T answer)> cases,
    ValueId Function() readTag,
    _Typed Function(T answer, int from, int to) arm,
  ) {
    if (cases.isEmpty) _unreachable();
    assert(cases.indexed.skip(1).every((c) => cases[c.$1 - 1].$1 <= c.$2.$1));
    final starts = [
      for (var i = 0; i < cases.length; i++)
        if (i == 0 || cases[i - 1].$2 != cases[i].$2) i,
      cases.length,
    ];
    ValueId? tag;
    if (_outline && sources._asked == null && starts.length > 2) {
      // Only the end tells the order of the tags.
      final order = [for (var i = 0; i < cases.length; i++) i]
        ..sort(
          (a, b) => (_tagNames[cases[a].$1] ?? '').compareTo(
            _tagNames[cases[b].$1] ?? '',
          ),
        );
      _Typed among(int at) {
        final i = order[at];
        _Typed own() => arm(cases[i].$2, i, i + 1);
        if (at == order.length - 1) return own();
        return _choose(
          _define(WordEquals(tag ??= readTag(), _tagNumber(cases[i].$1))),
          own,
          () => among(at + 1),
        );
      }

      return among(0);
    }
    _Typed select(int lo, int hi) {
      final from = starts[lo];
      if (hi == lo + 1) return arm(cases[from].$2, from, starts[hi]);
      final mid = (lo + hi) ~/ 2;
      final test = _define(
        IntLess(tag ??= readTag(), _tagNumber(cases[starts[mid]].$1)),
      );
      return _choose(test, () => select(lo, mid), () => select(mid, hi));
    }

    return select(0, starts.length - 1);
  }

  /// Reads the member that [resolved] names of a receiver of the type [on], or
  /// writes [value] to it.
  _Typed _field(
    _Typed receiver,
    Node? target,
    PropertyAccessorElement resolved, {
    _Typed? value,
    DartType? on,
    Node? name,
  }) => _sendTo(
    resolved,
    receiver,
    _message(value == null ? .getter : .setter, resolved.name),
    [if (value != null) (name: null, value: value)],
    _declaredBy(resolved, resolved.returnType, target: target, on: on),
    resolved.returnType,
    target: target,
    name: name,
  );

  _Typed _access(
    _Member member,
    _Typed self,
    List<_Argument> args, {
    bool dynamicCall = false,
    bool Function()? isOwn,
  }) {
    final _Member(:routine, :field, :handler) = member;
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
      checks: dynamicCall || routine.inherited != null,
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

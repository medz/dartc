part of '../dartc_frontend.dart';

/// Members of the program's own classes.
extension on _Builder {
  _Typed _invocation(MethodInvocation node) {
    if (_stderrLine(node) case final value?) return value;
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
      default:
        return null;
    }
  }

  _Typed _method(_Typed receiver, MethodInvocation call) {
    final resolved = call.methodName.element, name = call.methodName.name;
    final args = _arguments(call.argumentList);
    if (resolved == null) {
      throw const _OutsideSlice();
    }
    final result = switch (call.staticInvokeType) {
      FunctionType(:final returnType) => returnType,
      _ => library.typeProvider.dynamicType,
    };
    return _send(
      receiver,
      _message(.method, name, call.typeArgumentTypes),
      args,
      switch (resolved.baseElement) {
        final ExecutableElement base => _seen(result, base, base.returnType),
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
        c.member(message, after: after) ?? (throw const _OutsideSlice());
    if (self.kind case final _Instances kind) {
      if (held ?? _declared(result) case final result?) {
        final targets = [for (final c in kind.classes) (c.tag, lookup(c))];
        if (_needsTable(targets)) {
          final key = '${_messageKey(message, args)}${_afterKey(after)}';
          return _callSelected(
            targets,
            (library: 'dartc:members', name: '${kind.key}.$key'),
            [self, for (final a in args) a.value],
            result,
            (f, member, words) {
              f._bounding(member.routine);
              final own = f._sharing([
                for (final c in kind.classes)
                  if (lookup(c) == member) c,
              ], member);
              return f._access(
                member,
                words.first.as(own),
                _passed(args, words),
              );
            },
          );
        }
      }
    }
    return _dispatch(self, lookup, (member, self) {
      _bounding(member.routine);
      final value = _access(member, self, args);
      return held == null ? value : _as(value, held);
    });
  }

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
    final (:access, :name, library: from, :types) = message;
    final private = name.startsWith('_') ? '${from.uri} ' : '';
    final given = args.map((a) => '${a.name ?? ''}:${a.value.kind.key}');
    return '${access.name} $private$name[${types.map(_typeKey).join(',')}]'
        '(${given.join(',')})';
  }

  /// The [args] where a function has the receiver and them as [words].
  List<_Argument> _passed(List<_Argument> args, List<_Typed> words) => [
    for (final (i, a) in args.indexed) (name: a.name, value: words[i + 1]),
  ];

  /// The [args] of a call that can reach any class with the interface [type].
  /// An object is then only known by the type of its parameter there, so that
  /// one function serves all calls. Otherwise each class of an argument would
  /// need its own code in every class of the receiver.
  List<_Argument> _asDeclared(
    InterfaceType type,
    _Message message,
    List<_Argument> args,
  ) {
    final (:access, :name, library: from, :types) = message;
    final e = type.element.getInterfaceMember(
      .forLibrary(from, access == .setter ? '$name=' : name),
    );
    if (e == null || access == .call) return args;
    final owner = type.asInstanceOf(
      e.baseElement.enclosingElement as InterfaceElement,
    )!;
    final target = _Routine(e.baseElement, [...owner.typeArguments, ...types]);
    final positional = e.baseElement.formalParameters.where(
      (p) => p.isPositional,
    );
    _Typed declared(FormalParameterElement p, _Typed value) {
      final type = target.typeOf(p), kind = sources._declared(type);
      final fits = switch ((value.kind, kind)) {
        (final _Instances own, _Instances() || _Value.managed) =>
          own.bounds.every((t) => _isSubtype(t, type)) &&
              (!own.nullable || library.typeSystem.isNullable(type)),
        _ => false,
      };
      return fits ? _as(value, kind!) : value;
    }

    return [
      for (final (i, a) in args.indexed)
        (
          name: a.name,
          value: switch (a.name) {
            null => declared(positional.elementAt(i), a.value),
            final name => declared(
              e.baseElement.formalParameters.firstWhere((p) => p.name == name),
              a.value,
            ),
          },
        ),
    ];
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
    final key =
        '${_messageKey(message, args)} ${result.key}${_afterKey(after)}';
    return _defer(
      (library: 'dartc:members', name: '${kind.key}.$key'),
      values,
      result,
      (f, words) {
        final classes = f.objects.all(kind), given = f._passed(args, words);
        if (classes.length > 4 * _few) {
          final declared = f._asDeclared(kind.types.first, message, given);
          if (f._messageKey(message, declared) !=
              f._messageKey(message, given)) {
            return f._sendLater(words.first, message, declared, result, after);
          }
        }
        return f._send(
          words.first.as(_Instances(classes)),
          message,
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
      ..._bindArguments(target, args, dynamicCall: dynamicCall),
    ]);
  }

  _Argument _argument(Argument a) => (
    name: a is NamedArgument ? a.name.lexeme : null,
    value: _expression(a.argumentExpression),
  );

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
      (target, from, to) => emit(
        target,
        receiver.as(_sharing(classes.sublist(from, to), target)),
      ),
    );
  }

  /// What the implementation [member] of several [classes] knows of `this`.
  /// More generic classes can turn up later, so it does not name them. What
  /// Object declares is no code that could be built once for all.
  _Instances _sharing(List<_Class> classes, _Member member) {
    final generic = classes.any((c) => c.type.typeArguments.isNotEmpty);
    final code = member.handler ?? member.routine;
    final owner = code.element.enclosingElement;
    if (classes.length == 1 ||
        !generic ||
        owner is! InterfaceElement ||
        owner is ClassElement && owner.isDartCoreObject) {
      return _Instances(classes);
    }
    final count = owner.typeParameters.length;
    return _Instances(
      const [],
      types: [
        owner.instantiate(
          typeArguments: code.types.sublist(0, count),
          nullabilitySuffix: .none,
        ),
      ],
    );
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
      return _callMember(routine, self, args, dynamicCall: dynamicCall);
    }
    if (args.isEmpty) return _readField(self.word, field);
    _writeField(self.word, field, _checked(field.type, args.single.value));
    return _null;
  }

  /// Whether [other] is the object [self]. No other kind of value is.
  _Typed _sameObject(_Typed self, _Typed other) =>
      other.kind is _Instances || other.kind == _Value.managed
      ? _boolean(_define(WordEquals(self.word, other.word)))
      : _flag(false);

  // The size lets another field of the same object be read before a test
  // selects it.
  _Typed _readField(ValueId receiver, _Field field) => _Typed(field.kind, [
    for (final (i, lane) in field.kind.lanes.indexed)
      _define(
        ReadField(
          receiver,
          field.slot + i,
          reference: lane.traced,
          size: field.size,
        ),
      ),
  ]);

  void _writeField(ValueId receiver, _Field field, _Typed value) {
    final words = _as(value, field.kind).lanes;
    for (final (i, lane) in field.kind.lanes.indexed) {
      _define(
        WriteField(
          receiver,
          field.slot + i,
          words[i],
          reference: lane.traced,
          size: field.size,
        ),
      );
    }
  }
}

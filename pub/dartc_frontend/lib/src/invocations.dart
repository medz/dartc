part of '../dartc_frontend.dart';

enum _Access() {
  method,
  getter,
  setter,

  /// A call of the object itself, which has the method `call` or nothing.
  call,
}

String _symbolText(SymbolLiteral node) =>
    node.components.map((p) => p.lexeme).join('.');

extension on _Builder {
  _Typed _symbol(String name, LibraryElement? from) =>
      _object(sources._symbolObject(name, from), sources._symbolClass);

  /// The constant list of the instances of [c] that [words] are. A program can
  /// take what it reads from the list for any object.
  _Typed _objectList(DartType element, _Class c, List<_Word> words) {
    if (words.isNotEmpty) sources._makeGeneral(c.kind);
    return _object(
      sources._constantList(element, words),
      objects.own('_UnmodifiableList', [element]),
    );
  }

  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14603-L14629)
  _Typed _missing(
    _Routine? handler,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
  ) {
    final provider = library.typeProvider;
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final names = [
      for (final a in args)
        if (a.name case final name?) sources._symbolObject(name),
    ];
    final values = [
      for (final named in [false, true])
        for (final a in args)
          if ((a.name != null) == named) a.value,
    ];
    final cls = objects.own('_MissedCall', const []);
    final fields = {for (final f in cls.fields.keys) f.field.name: f};
    final symbol = access == .setter ? '$name=' : name;
    final invocation = _newObject(cls, {
      fields['_access']!: _number(
        access == .call ? _Access.method.index : access.index,
      ),
      fields['memberName']!: _symbol(symbol, from),
      fields['typeArguments']!: types.any(_isOpen)
          ? _filledList('_UnmodifiableList', provider.typeType, [
              for (final t in types) _typeOfWord(_typeWord(t)),
            ])
          : _objectList(provider.typeType, sources._typeClass, [
              for (final t in types) sources._typeObject(t, library),
            ]),
      fields['_arguments']!: _filledList(
        '_UnmodifiableList',
        provider.dynamicType,
        values,
      ),
      fields['_names']!: _objectList(
        provider.symbolType,
        sources._symbolClass,
        names,
      ),
    });
    final given = [(name: null, value: invocation)];
    return handler == null
        ? _send(
            receiver,
            _message(.method, 'noSuchMethod'),
            given,
            provider.dynamicType,
          )
        : _callMember(handler, receiver, given);
  }

  /// Tells [handler], or the noSuchMethod of whatever class [receiver] has, of
  /// a call of [target], which has no code. Every parameter has a value then,
  /// and the result has the type that [target] promises.
  _Typed _forward(
    _Routine? handler,
    _Routine target,
    _Typed receiver,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final e = target.element;
    final slots = _argumentSlots(e, args.map((a) => a.name));
    if (slots == null) {
      if (dynamicCall) _absentMember();
      throw const _OutsideSlice();
    }
    final access = switch (e) {
      GetterElement() => _Access.getter,
      SetterElement() => _Access.setter,
      _ => _Access.method,
    };
    final result = _missing(
      handler,
      receiver,
      (
        access: access,
        name: e.name!,
        library: e.library,
        types: [
          for (final p in e.typeParameters)
            target.resolve(p.instantiate(nullabilitySuffix: .none)),
        ],
        isOwn: false,
      ),
      [
        for (final (i, p) in e.formalParameters.indexed)
          (
            name: p.isNamed ? p.name : null,
            value: switch (slots[i]) {
              // Its default can be null whatever its type is.
              null => _default(p),
              final slot => _checked(target.typeOf(p), args[slot].value),
            },
          ),
      ],
    );
    return access == .setter
        ? _null
        : _checked(target.resolve(e.returnType), result);
  }
}

/// Members that no static type promises.
extension on _Builder {
  Never _absentMember() => _fail(.missingMethod);

  /// Whether [method] takes as many type arguments as it got, and [args].
  bool _applies(_Routine method, List<_Argument> args) {
    final e = method.element, owner = e.enclosingElement;
    final outer = owner is InstanceElement ? owner.typeParameters.length : 0;
    return method.types.length == outer + e.typeParameters.length &&
        _argumentSlots(e, args.map((a) => a.name)) != null;
  }

  /// Evaluates the arguments before looking up the method.
  _Typed _dynamicMethod(_Typed receiver, MethodInvocation node) {
    final args = _arguments(node.argumentList);
    return _dynamicSend(
      receiver,
      _message(.method, node.methodName.name, node.typeArgumentTypes),
      args,
    );
  }

  _Typed _dynamicField(_Typed receiver, String name, [_Typed? value]) =>
      _dynamicSend(
        receiver,
        _message(value == null ? .getter : .setter, name),
        [if (value != null) (name: null, value: value)],
      );
}

part of '../dartc_frontend.dart';

enum _Access() {
  method,
  getter,
  setter,

  /// A call of the object itself, which has the method `call` or nothing.
  call,
}

extension on _Builder {
  _Typed _symbol(String name, LibraryElement? from) =>
      _object(sources._symbolObject(name, from), sources._symbolClass);

  _Typed _objectList(DartType element, List<_Word> words) => _object(
    sources._constantList(element, words),
    objects.own('_UnmodifiableList', [element]),
  );

  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L14605-L14631)
  _Typed _missing(
    _Routine? handler,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
  ) {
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
      fields['typeArguments']!: types.any((t) => t.isOpen)
          ? _filledList('_UnmodifiableList', model.typeType, [
              for (final t in types) _typeOfWord(_typeWord(t)),
            ])
          : _objectList(model.typeType, [
              for (final t in types) sources._typeObject(t),
            ]),
      fields['_arguments']!: _filledList(
        '_UnmodifiableList',
        model.dynamicType,
        values,
      ),
      fields['_names']!: _objectList(model.symbolType, names),
    });
    final given = [(name: null, value: invocation)];
    return handler == null
        ? _send(
            receiver,
            _message(.method, 'noSuchMethod'),
            given,
            model.dynamicType,
          )
        : _callMember(handler, receiver, given);
  }

  /// Whether [args] are what a function with one parameter without a name takes.
  bool _isAlone(List<_Argument> args) =>
      args.length == 1 && args.single.name == null;

  /// Calls the noSuchMethod of Object, which a function and a record have.
  _Typed _refused(_Typed receiver, List<_Argument> args) => _callMember(
    _Routine(model.objectType.element.getMethod('noSuchMethod')!, const []),
    receiver,
    args,
  );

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
        name: e.name,
        library: e.library,
        types: [for (final p in e.typeParameters) target.resolve(p.type)],
        isOwn: false,
      ),
      [
        for (final (i, p) in e.formalParameters.indexed)
          (
            name: p.isNamed ? p.name : null,
            value: switch (slots[i]) {
              // Its default can be null whatever its type is.
              null => _default(p),
              // Nor can the function of a forwarder tell a default from null.
              final slot => _checked(
                handler == null ? target.typeOf(p) : target.resolve(p.type),
                args[slot].value,
              ),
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

  /// Whether [method] takes as many of [args], of their names.
  bool _applies(_Routine method, List<_Argument> args) =>
      _argumentSlots(method.element, args.map((a) => a.name)) != null;

  /// Evaluates the arguments before looking up the method.
  _Typed _dynamicMethod(_Typed receiver, Node node, String name) {
    final args = _arguments(node);
    return _dynamicSend(
      receiver,
      _message(.method, name, source.arguments(node)),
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

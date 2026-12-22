part of '../dartc_frontend.dart';

enum _Access() {
  method,
  getter,
  setter,
}

/// A missing member's selector and argument names are fixed at its call site.
/// Its argument values belong to this particular evaluation.
final class _Invocation(
  final _Access access,
  final int member,
  final List<int?> names,
  final List<_Kind> kinds,
) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  late final positional = [
    for (final (i, name) in names.indexed)
      if (name == null) i,
  ];
  late final named = {for (final (i, name) in names.indexed) ?name: i};
  @override
  String get key =>
      '$access$member:${names.join('.')}/${kinds.map((k) => k.key).join('.')}';
}

String _symbolText(SymbolLiteral node) {
  final parts = node.components;
  if (parts.length > 1 && parts.any((p) => p.lexeme.startsWith('_'))) {
    throw const _OutsideSlice();
  }
  return parts.map((p) => p.lexeme).join('.');
}

/// The arguments of an Invocation by position or by name.
final class _ArgumentView(final _Invocation shape, final String property)
    implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => '${shape.key}.$property';
}

extension on _Builder {
  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14603-L14629)
  _Typed _missing(
    _Routine handler,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
  ) {
    final parameters = handler.element.formalParameters;
    if (executable && handler.library.isDartCore) _absentMember();
    if (handler.library.isInSdk ||
        parameters.length != 1 ||
        sources._declared(handler.typeOf(parameters.single)) !=
            _Value.invocation ||
        args.any(
          (a) => executable
              ? !_representable(a.value.kind)
              : a.value.kind != _Value.integer,
        )) {
      throw const _OutsideSlice();
    }
    final (:access, :name, library: from, types: _) = message;
    final shape = _Invocation(
      access,
      objects.symbol(access == .setter ? '$name=' : name, from),
      [
        for (final a in args)
          a.name == null ? null : objects.symbol(a.name!, library),
      ],
      [for (final a in args) a.value.kind],
    );
    // A scalar-only invocation stays in the caller's frame. A handler
    // may pass it on or collect before reading any of the arguments.
    final lanes = [for (final kind in shape.kinds) ...kind.lanes];
    final refs = [
      for (final (i, lane) in lanes.indexed)
        if (lane.traced) i,
    ];
    final tag = refs.isEmpty
        ? null
        : sources._traced((strong: refs, weak: null));
    final invocation = _define(
      NewInstance(tag, lanes.length, storage: tag == null ? .frame : .heap),
    );
    final words = [for (final a in args) ...a.value.lanes];
    for (final (i, lane) in lanes.indexed) {
      _define(WriteField(invocation, i, words[i], reference: lane.traced));
    }
    return _callMember(handler, receiver, [
      (name: null, value: .of(shape, invocation)),
    ]);
  }

  _Typed? _invocationProperty(_Invocation shape, _Typed value, String name) =>
      switch (name) {
        'memberName' => .of(_Value.symbol, _literal(shape.member)),
        'isMethod' => _flag(shape.access == .method),
        'isGetter' => _flag(shape.access == .getter),
        'isSetter' => _flag(shape.access == .setter),
        'isAccessor' => _flag(shape.access != .method),
        'positionalArguments' ||
        'namedArguments' ||
        'typeArguments' => value.as(_ArgumentView(shape, name)),
        _ => null,
      };

  _Typed? _viewProperty(_ArgumentView view, String name) {
    final count = switch (view.property) {
      'namedArguments' => view.shape.named.length,
      'positionalArguments' => view.shape.positional.length,
      _ => 0,
    };
    return switch (name) {
      'length' => _number(count),
      'isEmpty' => _flag(count == 0),
      'isNotEmpty' => _flag(count != 0),
      _ => null,
    };
  }

  /// The argument that a literal [index] selects. A name that the call did
  /// not give reads as null.
  _Typed _viewed(_ArgumentView view, _Typed value, Expression index) {
    final shape = view.shape;
    int? slot;
    if (view.property == 'namedArguments' && index is SymbolLiteral) {
      slot = shape.named[objects.symbol(_symbolText(index), library)];
      if (slot == null) return _null;
    } else if (view.property == 'positionalArguments' &&
        index is IntegerLiteral) {
      slot = shape.positional.elementAtOrNull(index.value ?? -1);
    }
    if (slot == null) throw const _OutsideSlice();
    final first = shape.kinds
        .take(slot)
        .fold(0, (n, kind) => n + kind.lanes.length);
    final kind = shape.kinds[slot];
    return _Typed(kind, [
      for (final (i, lane) in kind.lanes.indexed)
        _define(ReadField(value.word, first + i, reference: lane.traced)),
    ]);
  }
}

/// Dynamic selection can only use source implementations when a public
/// core member with the same name cannot intercept the call.
extension on _Builder {
  Never _absentMember() => _fail(.missingMethod);

  /// Calls the member that the class of [receiver] turns out to have. Until
  /// every class is known, a function that is built last makes the choice.
  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14603-L14629)
  /// [Getter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15113-L15135)
  /// [Setter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15936-L15957)
  _Typed _dynamicSend(_Typed receiver, _Message message, List<_Argument> args) {
    final kind = receiver.kind;
    if (_coreType(kind) case final core?) {
      if (_declares(core.element, message)) throw const _OutsideSlice();
      _absentMember();
    }
    if (kind is _Instances && kind.types.isEmpty) {
      return _dynamicAmong(receiver, kind.classes, message, args);
    }
    final all = kind is _Instances ? kind : null;
    final values = [
      all == null ? _toGeneral(receiver) : receiver,
      for (final a in args) a.value,
    ];
    return _defer(
      (
        library: 'dartc:members',
        name: '${values.first.kind.key}.dynamic ${_messageKey(message, args)}',
      ),
      values,
      _Value.managed,
      (f, words) => f._dynamicAmong(
        words.first,
        all == null
            ? f.objects.within(f.library.typeProvider.objectType)
            : f.objects.all(all),
        message,
        [
          for (final (i, a) in args.indexed)
            (name: a.name, value: words[i + 1]),
        ],
      ),
    );
  }

  _Typed _dynamicAmong(
    _Typed receiver,
    List<_Class> classes,
    _Message message,
    List<_Argument> args,
  ) {
    final kind = receiver.kind, provider = library.typeProvider;
    for (final type in [
      if (kind is! _Instances || kind.nullable) provider.nullType,
      if (kind is! _Instances) ...[
        provider.intType,
        provider.doubleType,
        provider.stringType,
        provider.boolType,
      ],
    ]) {
      if (_declares(type.element, message)) throw const _OutsideSlice();
    }
    final selected = {
      for (final c in classes) c: ?_dynamicMember(c, message, args),
    };
    if (selected.isEmpty) _absentMember();
    final word = _toGeneral(receiver).word;
    if (kind is! _Instances ||
        kind.nullable ||
        classes.length != selected.length) {
      final tag = _define(ValueTag(word, _tags));
      var found = _literal(0);
      for (final c in selected.keys) {
        final match = _define(WordEquals(tag, _literal(c.tag)));
        found = _define(IntAdd(found, match));
      }
      _require(found, .missingMethod);
    }
    return _dispatch(
      .of(_Instances(selected.keys.toList()), word),
      (c) => selected[c]!,
      (member, self) =>
          member.routine.element.name == 'noSuchMethod' &&
              message.name != 'noSuchMethod'
          ? _missing(member.routine, self, message, args)
          : _access(member, self, args, dynamicCall: true),
    );
  }

  /// The member of [c] that takes [args], or else its own noSuchMethod.
  _Member? _dynamicMember(_Class c, _Message message, List<_Argument> args) {
    final found = c.member(message);
    // A getter can be callable, a method can be torn off, and a core
    // interface can declare what its runtime class supplies.
    if (found == null && _declares(c.element, message)) {
      throw const _OutsideSlice();
    }
    // Without type arguments each type parameter stands for its bound.
    if (found != null &&
        found.routine.element.typeParameters.length != message.types.length) {
      throw const _OutsideSlice();
    }
    return found != null &&
            (message.access != .method || _applies(found.routine.element, args))
        ? found
        : _sourceHandling(c);
  }

  bool _declares(InterfaceElement e, _Message message) {
    final (:access, :name, library: from, types: _) = message;
    return access == .setter
        ? e.lookUpSetter(name: name, library: from) != null
        : e.lookUpGetter(name: name, library: from) != null ||
              e.lookUpMethod(name: name, library: from) != null;
  }

  _Member? _sourceHandling(_Class c) => switch (_handling(c)) {
    final member? when !member.routine.library.isInSdk => member,
    _ => null,
  };

  bool _applies(ExecutableElement method, List<_Argument> args) =>
      _argumentSlots(method, args.map((a) => a.name)) != null;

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

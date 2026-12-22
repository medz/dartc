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

  /// Tells [handler] of a call of [target], which has no code. Every parameter
  /// has a value then, and the result has the type that [target] promises.
  _Typed _forward(
    _Routine handler,
    _Routine target,
    _Typed receiver,
    List<_Argument> args, {
    required bool dynamicCall,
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
      (access: access, name: e.name!, library: e.library, types: const []),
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

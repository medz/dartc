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
    ExecutableElement handler,
    _Typed receiver,
    String name,
    List<_Argument> args, {
    _Access access = .method,
  }) {
    if (executable && handler.library.isDartCore) _absentMember();
    if (handler.library.isInSdk ||
        handler.formalParameters.length != 1 ||
        sources._declared(handler.formalParameters.single.type) !=
            _Value.invocation ||
        args.any(
          (a) => executable
              ? !_representable(a.value.kind)
              : a.value.kind != _Value.integer,
        )) {
      throw const _OutsideSlice();
    }
    final shape = _Invocation(
      access,
      objects.symbol(access == .setter ? '$name=' : name, element.library),
      [
        for (final a in args)
          a.name == null ? null : objects.symbol(a.name!, element.library),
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
      slot = shape.named[objects.symbol(_symbolText(index), element.library)];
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
  Never _absentMember() => _callError(.missingMethod, 'NoSuchMethodError');

  _Typed _dynamicTargets(
    _Typed receiver,
    ExecutableElement? Function(InterfaceElement) member,
  ) {
    final kind = receiver.kind;
    final provider = element.library.typeProvider;
    if (_coreType(kind) case final core?) {
      if (member(core.element) != null) throw const _OutsideSlice();
      _absentMember();
    }
    if (kind is! _Instances && !_representable(kind)) {
      throw const _OutsideSlice();
    }
    for (final type in [
      if (kind is! _Instances || kind.nullable) provider.nullType,
      if (kind is! _Instances) ...[
        provider.intType,
        provider.doubleType,
        provider.stringType,
        provider.boolType,
      ],
    ]) {
      if (member(type.element) != null) throw const _OutsideSlice();
    }
    final selected = <_Class>[];
    for (final c
        in kind is _Instances ? kind.classes : objects.classes.values) {
      if (c.element case ClassElement(isAbstract: true)) continue;
      if (member(c.element) != null) {
        selected.add(c);
      }
    }
    if (selected.isEmpty) _absentMember();
    final word = _toGeneral(receiver).word;
    if (kind is! _Instances ||
        kind.nullable ||
        kind.classes.length != selected.length) {
      final tag = _define(ValueTag(word, _tags));
      var found = _literal(0);
      for (final c in selected) {
        final match = _define(WordEquals(tag, _literal(c.tag)));
        found = _define(IntAdd(found, match));
      }
      _require(found, .missingMethod, 'NoSuchMethodError');
    }
    return .of(_Instances(selected), word);
  }

  MethodElement? _handler(InterfaceElement e) {
    final m = e.lookUpConcreteMethod('noSuchMethod', element.library);
    return m == null || m.library.isInSdk ? null : m;
  }

  bool _applies(ExecutableElement method, MethodInvocation node) =>
      method.name == node.methodName.name &&
      _argumentSlots(
            method,
            node.argumentList.arguments.map(
              (a) => a is NamedArgument ? a.name.lexeme : null,
            ),
          ) !=
          null;

  /// Evaluate the arguments before looking up the method.
  _Typed _dynamicMethod(_Typed receiver, MethodInvocation node) {
    final args = _arguments(node.argumentList);
    final name = node.methodName.name;
    MethodElement? method(InterfaceElement e) {
      final m = e.lookUpConcreteMethod(name, element.library);
      // A getter can be callable and a core interface can declare an
      // abstract method supplied by its runtime class. Neither is missing.
      if (m == null &&
          (e.lookUpGetter(name: name, library: element.library) != null ||
              e.lookUpMethod(name: name, library: element.library) != null)) {
        throw const _OutsideSlice();
      }
      if (m != null && _applies(m, node)) return m;
      return _handler(e);
    }

    return _dispatch(
      _dynamicTargets(receiver, method),
      (c) => method(c.element)!,
      (m, self) => _applies(m, node)
          ? _callMember(m, self, args, dynamicCall: true)
          : _missing(m, self, name, args),
    );
  }

  /// [Getter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15113-L15135)
  /// [Setter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15936-L15957)
  _Typed _dynamicField(_Typed receiver, String name, [_Typed? value]) {
    ExecutableElement? field(InterfaceElement e) {
      if (value != null) {
        return e.lookUpSetter(name: name, library: element.library) ??
            _handler(e);
      }
      final get = e.lookUpGetter(name: name, library: element.library);
      // Reading a method would produce a tear-off.
      if (get == null &&
          e.lookUpMethod(name: name, library: element.library) != null) {
        throw const _OutsideSlice();
      }
      return get ?? _handler(e);
    }

    return _dispatch(
      _dynamicTargets(receiver, field),
      (c) => field(c.element)!,
      (accessor, self) => accessor is PropertyAccessorElement
          ? _access(accessor, self, value)
          : _missing(accessor, self, name, [
              if (value != null) (name: null, value: value),
            ], access: value == null ? .getter : .setter),
    );
  }
}

part of '../dartc_frontend.dart';

/// Members of the program's own classes.
extension on _Builder {
  _Typed _invocation(MethodInvocation node) {
    if (executable) {
      if (_stderrLine(node) case final value?) return value;
    }
    if (_processSymbol(node) case final symbol?) {
      final kind = sources._declared(node.staticType)!;
      return .of(kind, _define(FunctionReference(symbol)));
    }
    final target = node.target, resolved = node.methodName.element;
    // The type argument of a symbol lookup is part of its static type.
    if (node.typeArguments != null &&
            !_ffi(target?.staticType, 'DynamicLibrary') ||
        node.isCascaded ||
        node.isNullAware && target != _tested?.source) {
      throw const _OutsideSlice();
    }
    switch (resolved) {
      case LocalFunctionElement():
        return _callFunction(
          _functionValue(node.methodName),
          _arguments(node.argumentList),
        );
      case final TopLevelFunctionElement function when _directReceiver(target):
        return _call(function, node.argumentList);
      case MethodElement(isStatic: true) && final method:
        final direct =
            target is! PrefixedIdentifier || _directReceiver(target.prefix);
        if (!direct) throw const _OutsideSlice();
        return _isApply(method)
            ? _apply(node)
            : _call(method, node.argumentList);
    }
    final receiver = _receiver(target);
    if (resolved?.library?.isInSdk ?? true) {
      if (_builtInCall(receiver, node) case final value?) return value;
    }
    if (resolved != null &&
        (resolved is! MethodElement || !_instanceMember(resolved))) {
      throw const _OutsideSlice();
    }
    if (executable &&
        node.methodName.name == 'toString' &&
        node.argumentList.arguments.isEmpty &&
        target is! SuperExpression &&
        _representable(receiver.kind)) {
      return _stringOf(receiver);
    }
    return executable && resolved == null && target != null
        ? _dynamicMethod(receiver, node)
        : _method(receiver, node);
  }

  /// A method that the libraries of the language declare, by the family of
  /// its receiver.
  _Typed? _builtInCall(_Typed receiver, MethodInvocation node) {
    final name = node.methodName.name, list = node.argumentList;
    switch (receiver.kind) {
      case _Functions() when name == 'call':
        final type = node.target!.staticType!;
        return _callFunction(
          receiver,
          _arguments(list),
          dynamicCall: type is! FunctionType,
        );
      case final _ListOf kind:
        return _listCall(kind, receiver.word, name, _arguments(list));
      case _Value.string when name == 'codeUnitAt' || name == 'substring':
        return _stringCall(receiver.word, name, _arguments(list));
      case final _WeakHandle kind:
        return _eventCall(kind, receiver.word, name, list);
      case _Registration(:final action) when name == 'close':
        return _closeCallback(action);
      case _Value.watch when list.arguments.isEmpty:
        return _controlWatch(receiver.word, name);
      case _Value.nativeLibrary:
        return _libraryCall(receiver.word, node);
      case _Value.integer || _Value.floating || _Numbers()
          when name == 'remainder':
        return _remainder(receiver, _arguments(list).single.value);
      default:
        return null;
    }
  }

  /// num.remainder keeps the sign of the receiver.
  _Typed _remainder(_Typed left, _Typed right) {
    if (left.kind != _Value.floating && right.kind != _Value.floating) {
      throw const _OutsideSlice();
    }
    return .of(
      _Value.floating,
      _define(NumericCall(.remainder, [_asDouble(left), _asDouble(right)])),
    );
  }

  _Typed _method(_Typed receiver, MethodInvocation call) {
    final resolved = call.methodName.element, name = call.methodName.name;
    final args = _arguments(call.argumentList);
    if (!executable &&
        resolved == null &&
        args.any((a) => a.value.kind != _Value.integer)) {
      throw const _OutsideSlice();
    }
    return _dispatch(receiver, (c) => _lookupMethod(c, call), (target, self) {
      if (target.name == name) return _callMember(target, self, args);
      if (resolved != null) throw const _OutsideSlice();
      return _missing(target, self, name, args);
    });
  }

  ExecutableElement _lookupMethod(InterfaceElement c, MethodInvocation call) {
    final name = call.methodName.name, library = element.library;
    if (call.methodName.element case final MethodElement m
        when call.target is SuperExpression) {
      return m;
    }
    final target = c.lookUpConcreteMethod(name, library);
    if (target != null &&
        (!executable ||
            call.methodName.element != null ||
            _applies(target, call))) {
      return target;
    }
    if (target == null &&
        c.lookUpGetter(name: name, library: library) != null) {
      throw const _OutsideSlice();
    }
    return c.lookUpConcreteMethod('noSuchMethod', library) ??
        (throw const _OutsideSlice());
  }

  _Typed _callMember(
    ExecutableElement target,
    _Typed receiver,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    if (target is! ConstructorElement && !sources._supports(target)) {
      throw const _OutsideSlice();
    }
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
    ExecutableElement Function(InterfaceElement) lookup,
    _Typed Function(ExecutableElement target, _Typed self) emit,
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
      return emit(lookup(core.element).baseElement, receiver);
    }
    // A null receiver reached through dynamic needs noSuchMethod.
    if (kind is! _Instances || kind.nullable) throw const _OutsideSlice();
    final classes = kind.classes;
    final targets = [for (final c in classes) lookup(c.element).baseElement];
    return _selectByTag(
      targets.length,
      () => _define(ClassTag(receiver.word)),
      (i) => classes[i].tag,
      (lo, hi) {
        final first = targets[lo];
        if (!targets.getRange(lo + 1, hi).every((t) => t == first)) return null;
        return emit(
          first,
          lo == 0 && hi == targets.length
              ? receiver
              : receiver.as(_Instances(classes.sublist(lo, hi))),
        );
      },
    );
  }

  /// A whole range can share one implementation. Only a split needs the tag.
  _Typed _selectByTag(
    int count,
    ValueId Function() readTag,
    int Function(int) tagAt,
    _Typed? Function(int, int) arm,
  ) {
    ValueId? tag;
    _Typed select(int lo, int hi) {
      if (arm(lo, hi) case final result?) return result;
      final mid = (lo + hi) ~/ 2;
      final test = _define(IntLess(tag ??= readTag(), _literal(tagAt(mid))));
      return _choose(test, () => select(lo, mid), () => select(mid, hi));
    }

    return select(0, count);
  }

  /// Reads the member that [resolved] names, or writes [value] to it.
  _Typed _field(
    _Typed receiver,
    Expression? source,
    PropertyAccessorElement resolved, [
    _Typed? value,
  ]) {
    final name = resolved.name!, library = element.library;
    return _dispatch(
      receiver,
      (c) {
        if (source is SuperExpression) return resolved;
        final member = value == null
            ? c.lookUpGetter(name: name, library: library)
            : c.lookUpSetter(name: name, library: library);
        return member ?? (throw const _OutsideSlice());
      },
      (target, self) => _access(target as PropertyAccessorElement, self, value),
    );
  }

  _Typed _access(PropertyAccessorElement accessor, _Typed self, _Typed? value) {
    if (accessor case GetterElement(
      name: 'hashCode',
      enclosingElement: ClassElement(isDartCoreObject: true),
    )) {
      return _integer(_define(IdentityHash(self.word)));
    }
    final field = accessor.variable;
    if (field is! FieldElement || !accessor.isOriginVariable) {
      return _callMember(accessor, self, [
        if (value != null) (name: null, value: value),
      ]);
    }
    if (value == null) return _readField(self.word, field);
    _writeField(self.word, field, _checked(field.type, value));
    return _null;
  }

  // The size lets another field of the same object be read before a test
  // selects it.
  _Typed _readField(ValueId receiver, FieldElement field) {
    final kind = objects.fieldKind(field), slot = objects.slot(field);
    final size = objects.sizeWith(field);
    return _Typed(kind, [
      for (final (i, lane) in kind.lanes.indexed)
        _define(
          ReadField(receiver, slot + i, reference: lane.traced, size: size),
        ),
    ]);
  }

  void _writeField(ValueId receiver, FieldElement field, _Typed value) {
    final kind = objects.fieldKind(field), slot = objects.slot(field);
    final words = _as(value, kind).lanes, size = objects.sizeWith(field);
    for (final (i, lane) in kind.lanes.indexed) {
      _define(
        WriteField(
          receiver,
          slot + i,
          words[i],
          reference: lane.traced,
          size: size,
        ),
      );
    }
  }
}

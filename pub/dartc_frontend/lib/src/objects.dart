part of '../dartc_frontend.dart';

extension on _Builder {
  _Kind _instanceKind(InstanceCreationExpression node) {
    final c = node.constructorName.element;
    if (c == null ||
        node.isConst && !_inspects ||
        !_directConstructor(node.constructorName)) {
      throw const _OutsideSlice();
    }
    final type = _valueType(node.staticType);
    if (executable && type == _Value.weakHandle) {
      return _weakKind(node.staticType);
    }
    if (_inspects && type == _Value.nativeLibrary) return _Value.nativeLibrary;
    if (!c.isGenerative) throw const _OutsideSlice();
    return objects.of(c.enclosingElement).type;
  }

  bool _directConstructor(ConstructorName node) {
    final prefix = node.type.importPrefix?.element;
    return prefix == null ||
        prefix is PrefixElement && !prefix.fragments.any((f) => f.isDeferred);
  }

  ValueId _construct(InstanceCreationExpression node) {
    final c = node.constructorName.element!.baseElement;
    final kind = _instanceKind(node);
    if (node.isConst) {
      return _constant(node.computeConstantValue()?.value, kind);
    }
    if (kind is _WeakHandle) return _createHandle(kind, node.argumentList);
    if (kind == _Value.nativeLibrary) return _newLibrary(node);
    final args = _bindArguments(c, _arguments(node.argumentList));
    return _instantiate(c, (kind as _Instances).classes.single, args);
  }

  /// Direct calls and constructor tear-offs initialize the same object.
  /// Object itself needs only the allocation.
  ValueId _instantiate(
    ConstructorElement target,
    _Class cls,
    List<_Argument> args,
  ) {
    if (target.typeParameters.isNotEmpty) throw const _OutsideSlice();
    final receiver = _newObject(cls);
    if (!cls.element.thisType.isDartCoreObject) {
      _staticCall(
        target,
        [cls.type, for (final a in args) a.kind],
        [receiver, for (final a in args) a.value],
      );
    }
    return receiver;
  }

  /// An object that holds references is traced, so it lives on the heap.
  ValueId _newObject(_Class cls) {
    sources.layouts[cls.tag] = (strong: cls.references, weak: null);
    return _define(
      NewInstance(
        cls.tag,
        cls.fields.length,
        storage: cls.references.isEmpty ? .unlessEscaping : .heap,
      ),
    );
  }

  void _write(ValueId receiver, FieldElement field, ValueId value) {
    final slot = objects.slot(field);
    final reference = objects.traced(field);
    if (reference && !_inspects) {
      (sources.stores[element] ??= {}).add(field.baseElement);
    }
    _define(WriteField(receiver, slot, value, reference: reference));
  }

  MirFunction constructor(
    Declaration id,
    List<_Kind> types,
    ConstructorElement c,
  ) {
    if (!c.isGenerative || c.redirectedConstructor != null || c.isExternal) {
      throw const _OutsideSlice();
    }
    final cls = objects.of(c.enclosingElement);
    final members = cls.members;
    final source = cls.constructors[c];
    if (source == null && !c.isOriginImplicitDefault) {
      throw const _OutsideSlice();
    }
    _parameters(types);
    void write(FieldElement field, ValueId value) =>
        _write(_this, field, value);
    for (final group in members.whereType<FieldDeclaration>().where(
      (g) => !g.isStatic,
    )) {
      for (final v in group.fields.variables) {
        if (v.initializer case final init?) {
          final field = v.declaredFragment!.element as FieldElement;
          _building(init, () => write(field, _fieldValue(field, init)));
        }
      }
    }
    for (final p
        in c.formalParameters.whereType<FieldFormalParameterElement>()) {
      final field = p.field!;
      write(field, _convert(_locals[p]!, _kinds[p], objects.fieldKind(field)!));
    }
    final superArgs = <FormalParameterElement, _Argument>{};
    for (final p
        in c.formalParameters.whereType<SuperFormalParameterElement>()) {
      final parameter = p.superConstructorParameter!.baseElement;
      superArgs[parameter] = (
        name: parameter.isNamed ? parameter.name : null,
        kind: _kinds[p]!,
        value: _locals[p]!,
      );
    }
    for (final init in [...?source?.initializers]) {
      _building(init, () {
        switch (init) {
          case ConstructorFieldInitializer(:final fieldName, :final expression):
            final field = cls.element.getField(fieldName.name)!;
            write(field, _fieldValue(field, expression));
          case SuperConstructorInvocation(:final argumentList):
            for (final a in argumentList.arguments) {
              superArgs[a.correspondingParameter!.baseElement] = _argument(a);
            }
          default:
            throw const _OutsideSlice();
        }
      });
    }
    final parent = c.superConstructor?.baseElement;
    if (parent == null) throw const _OutsideSlice();
    if (!parent.enclosingElement.thisType.isDartCoreObject) {
      _callMember(parent, _receiverKind, _this, [
        for (final p in parent.formalParameters)
          superArgs[p.baseElement] ?? (throw const _OutsideSlice()),
      ]);
    }
    final body = source?.body;
    if (body is BlockFunctionBody) {
      if (_statement(body.block)) return _finish(id);
    } else if (body != null && body is! EmptyFunctionBody) {
      throw const _OutsideSlice();
    }
    _finishVoid();
    return _finish(id);
  }

  _Argument _argument(Argument a) {
    final e = a.argumentExpression;
    final kind = _kind(e);
    if (kind == null) throw const _OutsideSlice();
    final shape =
        kind == _Value.record &&
            a.correspondingParameter?.type.isDartCoreObject == true
        ? _shapes(e, kind)
        : null;
    final word = _expression(e, passing: true);
    return (
      name: a is NamedArgument ? a.name.lexeme : null,
      kind: shape ?? kind,
      value: shape == null ? word : _represented(e, word, shape),
    );
  }

  List<_Argument> _arguments(ArgumentList list) => [
    for (final a in list.arguments) _argument(a),
  ];

  ValueId _callMember(
    ExecutableElement target,
    _Instances kind,
    ValueId receiver,
    List<_Argument> args, {
    bool dynamicCall = false,
  }) {
    final result = _returned(target);
    if (target is! ConstructorElement &&
        target.returnType is! VoidType &&
        !(_inspects && _referenceResult(result)) &&
        result != _Value.integer &&
        result != _Value.boolean &&
        result != _Value.floating &&
        result != _Value.instance) {
      throw const _OutsideSlice();
    }
    if (target.typeParameters.isNotEmpty ||
        target is! ConstructorElement && !_signature(target, executable)) {
      throw const _OutsideSlice();
    }
    final bound = _bindArguments(target, args, dynamicCall: dynamicCall);
    return _staticCall(
      target,
      [kind, for (final a in bound) a.kind],
      [receiver, for (final a in bound) a.value],
    );
  }

  /// Class-tag tests partition receivers without repeating argument effects.
  ValueId _dispatch(
    _Instances kind,
    ValueId receiver,
    ExecutableElement Function(_Class) lookup,
    ValueId Function(ExecutableElement, _Instances) emit,
  ) {
    final classes = kind.classes;
    final targets = [for (final c in classes) lookup(c).baseElement];
    return _selectByTag(
      targets.length,
      () => _define(ClassTag(receiver)),
      (i) => classes[i].tag,
      (lo, hi) {
        final first = targets[lo];
        if (!targets.getRange(lo + 1, hi).every((t) => t == first)) return null;
        return emit(
          first,
          lo == 0 && hi == targets.length
              ? kind
              : _Instances(kind.classes.sublist(lo, hi)),
        );
      },
    );
  }

  /// A whole range can share one implementation. Only a split needs the tag.
  ValueId _selectByTag(
    int count,
    ValueId Function() readTag,
    int Function(int) tagAt,
    ValueId? Function(int, int) arm,
  ) {
    ValueId? tag;
    ValueId select(int lo, int hi) {
      if (arm(lo, hi) case final result?) return result;
      final mid = (lo + hi) ~/ 2;
      final test = _define(
        IntLess(tag ??= readTag(), _define(IntLiteral(tagAt(mid)))),
      );
      return _choose(test, () => select(lo, mid), () => select(mid, hi));
    }

    return select(0, count);
  }

  (_Instances, ValueId) _receiver(Expression? node) {
    if (node == null || node is SuperExpression || node is ThisExpression) {
      if (!_hasReceiver(element)) throw const _OutsideSlice();
      return (_receiverKind, _this);
    }
    final kind = _kind(node);
    // A null receiver reached through dynamic needs noSuchMethod.
    if (kind is! _Instances || kind.nullable) throw const _OutsideSlice();
    return (kind, _expression(node));
  }

  ExecutableElement _lookupMethod(_Class c, MethodInvocation call) {
    final name = call.methodName.name, library = element.library;
    if (call.methodName.element case final MethodElement m
        when call.target is SuperExpression) {
      return m;
    }
    final target = c.element.lookUpConcreteMethod(name, library);
    if (target != null &&
        (!_inspects ||
            call.methodName.element != null ||
            _applies(target, call))) {
      return target;
    }
    if (target == null &&
        c.element.lookUpGetter(name: name, library: library) != null) {
      throw const _OutsideSlice();
    }
    return c.element.lookUpConcreteMethod('noSuchMethod', library) ??
        (throw const _OutsideSlice());
  }

  ValueId _method(MethodInvocation call) {
    final resolved = call.methodName.element;
    if (executable &&
        resolved is MethodElement &&
        resolved.library.uri.toString() == 'dart:ffi' &&
        !call.isNullAware &&
        !call.isCascaded &&
        call.target != null) {
      if (resolved.enclosingElement?.name == 'NativeFinalizer') {
        return _eventCall(call, call.target!);
      }
      final symbol = _processSymbol(call);
      if (symbol == null) throw const _OutsideSlice();
      return _define(FunctionReference(symbol));
    }
    if (call.isNullAware && call.target != _tested?.source ||
        call.isCascaded ||
        call.typeArguments != null ||
        resolved != null &&
            (resolved is! MethodElement || !_hasReceiver(resolved))) {
      throw const _OutsideSlice();
    }
    if (call.target case final target?) {
      if (resolved is MethodElement &&
          resolved.library.isDartCore &&
          resolved.enclosingElement?.name == 'Finalizer') {
        return _eventCall(call, target);
      }
    }
    if (_inspects &&
        call.methodName.name == 'toString' &&
        call.argumentList.arguments.isEmpty &&
        call.target != null &&
        call.target is! SuperExpression &&
        _representable(_kind(call.target!))) {
      return _textOf(call.target!);
    }
    if (_inspects && resolved == null && call.target != null) {
      return _dynamicMethod(call);
    }
    final (kind, receiver) = _receiver(call.target);
    final args = _arguments(call.argumentList);
    if (!_inspects &&
        resolved == null &&
        args.any((a) => a.kind != _Value.integer)) {
      throw const _OutsideSlice();
    }
    return _dispatch(kind, receiver, (c) => _lookupMethod(c, call), (
      target,
      types,
    ) {
      if (target.name != call.methodName.name) {
        if (resolved != null) throw const _OutsideSlice();
        return _missing(target, types, receiver, call.methodName.name, args);
      }
      final result = _callMember(target, types, receiver, args);
      final to = _inspects ? _kind(call) : null;
      return _adjustResult(target, result, to);
    });
  }

  /// The selected implementation can return a subtype whose native
  /// representation differs from that advertised by the interface.
  ValueId _adjustResult(ExecutableElement target, ValueId value, _Kind? to) {
    if (!_inspects || to == null || target.returnType is VoidType) return value;
    return _convert(value, _functionResult(target), to);
  }

  ValueId _field(
    _Instances kind,
    ValueId receiver,
    Expression? source,
    PropertyAccessorElement resolved, [
    ValueId? value,
    _Kind written = _Value.integer,
  ]) {
    final name = resolved.name!, library = element.library;
    return _dispatch(
      kind,
      receiver,
      (c) {
        if (source is SuperExpression) return resolved;
        final member = value == null
            ? c.element.lookUpGetter(name: name, library: library)
            : c.element.lookUpSetter(name: name, library: library);
        return member ?? (throw const _OutsideSlice());
      },
      (target, types) {
        return _accessor(
          target as PropertyAccessorElement,
          types,
          receiver,
          resolved is GetterElement ? _precise(resolved.returnType) : null,
          value,
          written,
        );
      },
    );
  }

  ValueId _accessor(
    PropertyAccessorElement accessor,
    _Instances types,
    ValueId receiver,
    _Kind? resultKind,
    ValueId? value,
    _Kind written,
  ) {
    if (accessor case GetterElement(
      name: 'hashCode',
      enclosingElement: ClassElement(isDartCoreObject: true),
    )) {
      return _adjustResult(
        accessor,
        _define(IdentityHash(receiver)),
        resultKind,
      );
    }
    if (accessor.variable case final FieldElement field
        when accessor.isOriginVariable) {
      final stored = objects.fieldKind(field);
      if (stored == null) throw const _OutsideSlice();
      if (value == null) {
        final word = _define(
          ReadField(
            receiver,
            objects.slot(field),
            reference: objects.traced(field),
          ),
        );
        return _adjustResult(accessor, word, resultKind);
      }
      final arg = _checked(field.type, (
        name: null,
        kind: written,
        value: value,
      ));
      _write(receiver, field, _convert(arg.value, arg.kind, stored));
    } else {
      final result = _callMember(accessor, types, receiver, [
        if (value != null) (name: null, kind: written, value: value),
      ]);
      if (value == null) return _adjustResult(accessor, result, resultKind);
    }
    return value;
  }

  ValueId _fieldUpdate(
    CompoundAssignmentExpression node,
    Expression lhs,
    String op, [
    Expression? rhs,
  ]) {
    final setter = node.writeElement;
    if (setter is! SetterElement || !_hasReceiver(setter)) {
      throw const _OutsideSlice();
    }
    final (source, _) = _property(lhs);
    final type = setter.formalParameters.single.type;
    if (op == '=') {
      final (receivers, receiver) = _receiver(source);
      final (result: value, checked: arg) = _incoming(rhs!, type);
      _field(receivers, receiver, source, setter, arg.value, arg.kind);
      return value;
    }
    if (!_int(type)) throw const _OutsideSlice();
    final (kind, receiver) = _receiver(source);
    final getter = node.readElement;
    if (getter is! GetterElement || !_int(getter.returnType)) {
      throw const _OutsideSlice();
    }
    final old = _field(kind, receiver, source, getter);
    if (op == '??=') return old;
    if (rhs != null && _kind(rhs) != _Value.integer) {
      throw const _OutsideSlice();
    }
    final right = rhs == null ? _define(IntLiteral(1)) : _expression(rhs);
    final value = _integerOp(
      op == '++'
          ? '+'
          : op == '--'
          ? '-'
          : op.substring(0, op.length - 1),
      old,
      right,
    );
    _field(kind, receiver, source, setter, value);
    return node is PostfixExpression ? old : value;
  }

  ValueId _objectExpression(Expression node) {
    switch (node) {
      case InstanceCreationExpression():
        return _construct(node);
      case ThisExpression() when _hasReceiver(element):
        return _this;
      case AsExpression(:final expression, :final type)
          when _int(type.type) && _kind(expression) == _Value.integer:
        return _expression(expression);
      case SymbolLiteral():
        return _define(
          IntLiteral(objects.symbol(_symbolText(node), element.library)),
        );
      case MethodInvocation():
        return _method(node);
      case AssignmentExpression(:final leftHandSide, :final rightHandSide)
          when _inspects &&
              node.writeElement == null &&
              node.operator.lexeme == '=' &&
              (leftHandSide is PropertyAccess ||
                  leftHandSide is PrefixedIdentifier):
        final (source, member) = _property(leftHandSide);
        if (source == null) throw const _OutsideSlice();
        return _dynamicField(source, member.name, rightHandSide);
      case AssignmentExpression(leftHandSide: final IndexExpression lhs)
          when node.operator.lexeme == '=':
        return _propertyAt(lhs, node.rightHandSide);
      case AssignmentExpression(:final leftHandSide, :final rightHandSide)
          when node.writeElement is SetterElement &&
              _hasReceiver(node.writeElement as SetterElement):
        return _fieldUpdate(
          node,
          leftHandSide,
          node.operator.lexeme,
          rightHandSide,
        );
      case PrefixExpression(:final operand, :final operator) ||
              PostfixExpression(:final operand, :final operator)
          when node is CompoundAssignmentExpression:
        return _fieldUpdate(node, operand, operator.lexeme);
      case IndexExpression():
        if (node.target case final target? when _kind(target) is _WeakHandle) {
          return _propertyAt(node);
        }
        return _invocationIndex(node);
      case BinaryExpression(:final leftOperand, :final rightOperand)
          when node.operator.lexeme == '==' &&
              _kind(leftOperand) == _Value.symbol &&
              _kind(rightOperand) == _Value.symbol:
        return _define(
          WordEquals(_expression(leftOperand), _expression(rightOperand)),
        );
      case SimpleIdentifier() || PrefixedIdentifier() || PropertyAccess():
        return _objectProperty(node);
    }
    return executable ? _libraryExpression(node) : throw const _OutsideSlice();
  }

  ValueId _objectProperty(Expression node) {
    final (source, member) = _property(node);
    if (member.element case GetterElement(variable: final FieldElement field)
        when field.isStatic && field.isConst && !field.library.isInSdk) {
      if (source is PrefixedIdentifier && !_directReceiver(source.prefix)) {
        throw const _OutsideSlice();
      }
      if (executable && field.isEnumConstant) {
        return _define(ConstantReference(sources._enumConstant(field)));
      }
      if (_inspects) {
        return _constant(field.computeConstantValue(), _kind(node));
      }
    }
    if (source != null) {
      if ((member.name == 'isEven' || member.name == 'isOdd') &&
          member.element?.library?.isDartCore == true &&
          _kind(source) == _Value.integer) {
        final bit = _define(
          IntAnd(_expression(source), _define(IntLiteral(1))),
        );
        return member.name == 'isOdd'
            ? bit
            : _define(WordEquals(bit, _define(IntLiteral(0))));
      }
      if (_kind(source) case _WeakHandle(expando: false)
          when member.name == 'target') {
        return _define(ReadField(_expression(source), 0, reference: true));
      }
      if (_inspects &&
          member.element == null &&
          source.staticType is DynamicType) {
        return _dynamicField(source, member.name);
      }
      final observation = _invocationProperty(source, member.name);
      if (observation != null) return observation;
    }
    if (member.element case final GetterElement get when _hasReceiver(get)) {
      final (kind, receiver) = _receiver(source);
      return _field(kind, receiver, source, get);
    }
    throw const _OutsideSlice();
  }
}

typedef _Argument = ({String? name, _Kind kind, ValueId value});

extension on _Builder {
  (Expression?, SimpleIdentifier) _property(Expression node) => switch (node) {
    SimpleIdentifier() => (null, node),
    PrefixedIdentifier(:final prefix, :final identifier) => (
      prefix,
      identifier,
    ),
    PropertyAccess(
      target: final target?,
      :final propertyName,
      :final isNullAware,
    )
        when !isNullAware || target == _tested?.source =>
      (target, propertyName),
    _ => throw const _OutsideSlice(),
  };

  /// [value] in the word of [field].
  ValueId _fieldValue(FieldElement field, Expression value) {
    final stored = objects.fieldKind(field);
    if (stored == null) throw const _OutsideSlice();
    final arg = _evaluated(value, field.type);
    return _convert(arg.value, arg.kind, stored);
  }
}

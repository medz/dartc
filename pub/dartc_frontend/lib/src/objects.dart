part of '../dartc_frontend.dart';

extension on _Builder {
  _Kind _instanceKind(InstanceCreationExpression node) {
    final c = node.constructorName.element;
    if (c == null ||
        node.isConst ||
        !_directConstructor(node.constructorName)) {
      throw const _OutsideSlice();
    }
    if (executable && _valueType(node.staticType) == _Value.weakHandle) {
      return _weakKind(node.staticType);
    }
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
    if (kind is _WeakHandle) return _createHandle(kind, node.argumentList);
    final cls = (kind as _Instances).classes.single;
    final args = _arguments(node.argumentList);
    final receiver = _newObject(cls);
    _callMember(c, kind, receiver, args);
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
    final reference = !_int(field.type);
    if (reference) (sources.stores[element] ??= {}).add(field.baseElement);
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
          if (_kind(init) != _Value.integer) throw const _OutsideSlice();
          write(v.declaredFragment!.element as FieldElement, _expression(init));
        }
      }
    }
    for (final p
        in c.formalParameters.whereType<FieldFormalParameterElement>()) {
      write(p.field!, _locals[p]!);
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
    for (final init
        in source?.initializers ?? const <ConstructorInitializer>[]) {
      switch (init) {
        case ConstructorFieldInitializer(:final fieldName, :final expression)
            when _kind(expression) == _Value.integer:
          write(cls.element.getField(fieldName.name)!, _expression(expression));
        case SuperConstructorInvocation(:final argumentList):
          for (final a in argumentList.arguments) {
            superArgs[a.correspondingParameter!.baseElement] = _argument(a);
          }
        default:
          throw const _OutsideSlice();
      }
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
    final e = a.argumentExpression, kind = _kind(e);
    if (kind == null) throw const _OutsideSlice();
    return (
      name: a is NamedArgument ? a.name.lexeme : null,
      kind: kind,
      value: _expression(e),
    );
  }

  List<_Argument> _arguments(ArgumentList list) => [
    for (final a in list.arguments) _argument(a),
  ];

  ValueId _callMember(
    ExecutableElement target,
    _Instances kind,
    ValueId receiver,
    List<_Argument> args,
  ) {
    final result = _resultKind(target);
    if (target is! ConstructorElement &&
        target.returnType is! VoidType &&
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
    final bound = _bindArguments(target, args);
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
    if (target != null) return target;
    if (c.element.lookUpGetter(name: name, library: library) != null) {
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
      return _processSymbol(call);
    }
    if (call.isNullAware ||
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
    final (kind, receiver) = _receiver(call.target);
    final args = _arguments(call.argumentList);
    if (resolved == null && args.any((a) => a.kind != _Value.integer)) {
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
      return _callMember(target, types, receiver, args);
    });
  }

  ValueId _field(
    _Instances kind,
    ValueId receiver,
    Expression? source,
    PropertyAccessorElement resolved, [
    ValueId? value,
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
        final accessor = target as PropertyAccessorElement;
        if (accessor case GetterElement(
          name: 'hashCode',
          enclosingElement: ClassElement(isDartCoreObject: true),
        )) {
          return _define(IdentityHash(receiver));
        }
        if (accessor.variable case final FieldElement field
            when accessor.isOriginVariable) {
          if (value == null) {
            final slot = objects.slot(field);
            return _define(
              ReadField(receiver, slot, reference: !_int(field.type)),
            );
          }
          _write(receiver, field, value);
        } else {
          final result = _callMember(target, types, receiver, [
            if (value != null) (name: null, kind: _Value.integer, value: value),
          ]);
          if (value == null) return result;
        }
        return value;
      },
    );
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
    if (!_int(type)) {
      final kind = rhs == null ? null : _kind(rhs);
      if (op != '=' ||
          objects.declared(type) == null ||
          kind == null ||
          !_assignable(type, kind)) {
        throw const _OutsideSlice();
      }
      final (receivers, receiver) = _receiver(source);
      final value = _expression(rhs!);
      _field(receivers, receiver, source, setter, value);
      return value;
    }
    final (kind, receiver) = _receiver(source);
    ValueId? old;
    if (op != '=') {
      final getter = node.readElement;
      if (getter is! GetterElement || !_int(getter.returnType)) {
        throw const _OutsideSlice();
      }
      old = _field(kind, receiver, source, getter);
      if (op == '??=') return old;
    }
    if (rhs != null && _kind(rhs) != _Value.integer) {
      throw const _OutsideSlice();
    }
    final right = rhs == null ? _define(IntLiteral(1)) : _expression(rhs);
    final value = old == null
        ? right
        : _integerOp(
            op == '++'
                ? '+'
                : op == '--'
                ? '-'
                : op.substring(0, op.length - 1),
            old,
            right,
          );
    _field(kind, receiver, source, setter, value);
    return node is PostfixExpression ? old! : value;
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
      case PostfixExpression(:final operand, :final operator)
          when executable &&
              operator.lexeme == '!' &&
              _kind(operand) is _Instances:
        final value = _expression(operand);
        _require(_define(_not(IsNull(value))), .typeError, 'TypeError');
        return value;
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
        when executable && field.isEnumConstant) {
      if (source is PrefixedIdentifier && !_directReceiver(source.prefix)) {
        throw const _OutsideSlice();
      }
      final owner = field.enclosingElement as EnumElement;
      final cls = objects.of(owner);
      if (cls.fields.isNotEmpty) throw const _OutsideSlice();
      return _define(EnumLiteral(cls.tag, owner.constants.indexOf(field)));
    }
    if (source != null) {
      if (_int(source.staticType) &&
          member.element?.library?.isDartCore == true &&
          (member.name == 'isEven' || member.name == 'isOdd')) {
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

(Expression?, SimpleIdentifier) _property(Expression node) => switch (node) {
  SimpleIdentifier() => (null, node),
  PrefixedIdentifier(:final prefix, :final identifier) => (prefix, identifier),
  PropertyAccess(
    target: final target?,
    :final propertyName,
    isNullAware: false,
  ) =>
    (target, propertyName),
  _ => throw const _OutsideSlice(),
};

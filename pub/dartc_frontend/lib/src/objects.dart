part of '../dartc_frontend.dart';

/// The concrete classes a reference can denote, and whether it can be null.
/// Construction supplies a singleton, a conditional takes the union, and calls
/// carry that evidence. A reference of unknown origin can denote every class
/// of its static type.
final class _Instances(
  final List<_Class> classes, {
  final bool nullable = false,
}) implements _Kind {
  @override
  String get key =>
      '${classes.map((c) => '${c.element.name}@${c.tag}').join('|')}'
      '${nullable ? '?' : ''}';

  _Instances get nonNull => nullable ? _Instances(classes) : this;

  @override
  bool operator ==(Object other) => other is _Instances && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

_Kind? _joinKinds(_Kind? a, _Kind? b) {
  if (a == b) return a;
  if (a is _Functions && b is _Functions) {
    return _functions([...a.targets, ...b.targets]);
  }
  if (a == _Value.nullValue && b is _Instances) {
    return _Instances(b.classes, nullable: true);
  }
  if (b == _Value.nullValue && a is _Instances) {
    return _Instances(a.classes, nullable: true);
  }
  if (a is! _Instances || b is! _Instances) return null;
  return _Instances(
    ({...a.classes, ...b.classes}.toList())
      ..sort((a, b) => a.tag.compareTo(b.tag)),
    nullable: a.nullable || b.nullable,
  );
}

final class _Class(
  final ClassDeclaration node,
  final int tag,
  final _Objects objects,
) {
  late final type = _Instances([this]);
  late final element = node.declaredFragment!.element;
  late final fields = _fields();

  /// The slots of fields that hold references.
  late final references = [
    for (final MapEntry(key: field, value: slot) in fields.entries)
      if (!_int(field.type)) slot,
  ];
  late final constructors = {
    for (final c in node.body.members.whereType<ConstructorDeclaration>())
      c.declaredFragment!.element: (body: c.body, initializers: c.initializers),
    if (node.namePart case final PrimaryConstructorDeclaration c)
      c.declaredFragment!.element: (
        body: c.body?.body,
        initializers: c.body?.initializers ?? const <ConstructorInitializer>[],
      ),
  };

  Map<FieldElement, int> _fields() {
    final parent = element.supertype;
    if (element.typeParameters.isNotEmpty ||
        element.mixins.isNotEmpty ||
        parent == null) {
      throw const _OutsideSlice();
    }
    final slots = {
      if (!parent.isDartCoreObject) ...objects.of(parent.element).fields,
    };
    for (final f in _instanceFields(element)) {
      if (f.isLate ||
          f.isExternal ||
          !_int(f.type) && objects.declared(f.type) == null) {
        throw const _OutsideSlice();
      }
      slots[f] = slots.length;
    }
    return slots;
  }
}

final class _Objects(final Iterable<CompilationUnit> units) {
  late final _finalizable = <InterfaceElement, bool>{};

  // dart:ffi Finalizable includes nullable types and FutureOr recursively.
  bool includesFinalizable(DartType type) => switch (type) {
    TypeParameterType(:final bound) => includesFinalizable(bound),
    InterfaceType() when type.isDartAsyncFutureOr => includesFinalizable(
      type.typeArguments.single,
    ),
    InterfaceType() => finalizable(type.element),
    _ => false,
  };

  bool finalizable(InterfaceElement type) {
    bool marker(InterfaceElement e) =>
        e.name == 'Finalizable' && e.library.uri.toString() == 'dart:ffi';
    return _finalizable[type] ??=
        marker(type) || type.allSupertypes.any((t) => marker(t.element));
  }

  late final classes = {
    for (final (tag, node) in _classOrder(units).indexed)
      node.declaredFragment!.element: _Class(node, tag, this),
  };

  /// The tag of each class.
  late final tags = {for (final c in classes.values) c.element: c.tag};

  late final methods = {
    for (final c in classes.values)
      for (final m in c.node.body.members.whereType<MethodDeclaration>())
        m.declaredFragment!.element: m,
  };
  final _symbols = <(String, String), int>{};
  int symbol(String name, LibraryElement library) => _symbols.putIfAbsent((
    name.startsWith('_') ? '${library.uri}' : '',
    name,
  ), () => _symbols.length);

  /// What a reference of [type] can denote, if it is a closed user class
  /// that some concrete class implements.
  _Instances? declared(DartType type) {
    if (type is! InterfaceType || type.typeArguments.isNotEmpty) return null;
    final bound = type.element;
    if (!classes.containsKey(bound)) return null;
    final concrete = [
      for (final c in classes.values)
        if (!c.element.isAbstract &&
            (c.element == bound ||
                c.element.allSupertypes.any((s) => s.element == bound)))
          c,
    ];
    if (concrete.isEmpty) return null;
    return _Instances(concrete, nullable: type.nullabilitySuffix != .none);
  }

  /// What a reference of [type] can denote when code compiled elsewhere
  /// passes it: [declared], unless a class this front end does not number,
  /// such as an enum, implements the type or a type that its objects reach
  /// through fields.
  _Instances? closed(DartType type) => _closed(type, {});

  _Instances? _closed(DartType type, Set<InterfaceElement> seen) {
    final kind = declared(type);
    if (kind == null) return null;
    final bound = (type as InterfaceType).element;
    if (_unnumbered.any(
      (other) => other.allSupertypes.any((s) => s.element == bound),
    )) {
      return null;
    }
    if (!seen.add(bound)) return kind;
    try {
      for (final c in kind.classes) {
        for (final field in c.fields.keys) {
          if (!_int(field.type) && _closed(field.type, seen) == null) {
            return null;
          }
        }
      }
    } on _OutsideSlice {
      return null;
    }
    return kind;
  }

  /// Enums and class type aliases, which this front end does not number.
  late final _unnumbered = [
    for (final node in units.expand((u) => u.declarations))
      if (switch (node) {
            EnumDeclaration(:final declaredFragment) =>
              declaredFragment?.element,
            ClassTypeAlias(:final declaredFragment) =>
              declaredFragment?.element,
            _ => null,
          }
          case final InterfaceElement element)
        element,
  ];

  _Class of(InterfaceElement element) =>
      classes[element] ?? (throw const _OutsideSlice());

  int slot(FieldElement f) =>
      of(f.enclosingElement as InterfaceElement).fields[f.baseElement] ??
      (throw const _OutsideSlice());
}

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
    (sources.stores[element] ??= {}).add(field.baseElement);
    final slot = objects.slot(field);
    _define(WriteField(receiver, slot, value, reference: !_int(field.type)));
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
    final members = cls.node.body.members;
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
    final pair = classes.length == 2 ? (classes[0].tag, classes[1].tag) : null;
    return _selectByTag(
      targets.length,
      () => _define(ClassTag(receiver, pair: pair)),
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
        final (source, member) = _property(node);
        if (source != null) {
          if (_kind(source) case _WeakHandle(expando: false)
              when member.name == 'target') {
            return _define(ReadField(_expression(source), 0, reference: true));
          }
          final observation = _invocationProperty(source, member.name);
          if (observation != null) return observation;
        }
        if (member.element case final GetterElement get
            when _hasReceiver(get)) {
          final (kind, receiver) = _receiver(source);
          return _field(kind, receiver, source, get);
        }
    }
    return executable ? _libraryExpression(node) : throw const _OutsideSlice();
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

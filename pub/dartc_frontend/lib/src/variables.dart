part of '../dartc_frontend.dart';

/// A scalar capture needs neither a tag nor an edge in a traced layout.
_Value? _rawCell(VariableElement v) => switch (_valueType(v.type)) {
  _Value.integer => _Value.integer,
  _Value.boolean => _Value.boolean,
  _Value.floating => _Value.floating,
  _ => null,
};

extension on _Builder {
  /// References and unions share a traced environment.
  bool _heapCell(VariableElement v) =>
      _inspects &&
      (objects.declared(v.type) != null ||
          _listOf(v.type) != null ||
          const {
            _Value.managed,
            _Value.object,
            _Value.dynamicValue,
            _Value.string,
          }.contains(_valueType(v.type)));

  /// A variable written after its declaration must admit every value of
  /// its declared type, even if the initializer has a narrower domain.
  _Kind _storage(VariableElement v, _Kind initial) {
    if (!_inspects) return initial;
    // Every read of a captured or reassigned list uses its declared type.
    if (initial is _ListOf) {
      if (initial != _listOf(v.type) &&
          (_cells.containsKey(v) ||
              closures.plan(element).writes.containsKey(v))) {
        throw const _OutsideSlice();
      }
      return initial;
    }
    // The process arguments have the type of a list but not its layout.
    if (initial == _Value.stringList && _cells.containsKey(v)) {
      at = closures.plan(element).uses[v];
      throw const _OutsideSlice();
    }
    if (!_representable(initial)) return initial;
    if (_cells.containsKey(v)) return _rawCell(v) ?? _Value.managed;
    if (!closures.plan(element).writes.containsKey(v)) return initial;
    return objects.declared(v.type) ?? _precise(v.type);
  }

  void _declare(VariableDeclarationList variables) {
    // A self-closing listener is bound by its single assignment below.
    if (variables.isLate &&
        variables.isFinal &&
        _inspects &&
        variables.variables.every(
          (v) =>
              v.initializer == null &&
              _ffi(v.declaredFragment?.element.type, 'NativeCallable'),
        )) {
      return;
    }
    for (final variable in variables.variables) {
      final element = variable.declaredFragment!.element;
      final init = variable.initializer;
      if (init == null) {
        _declareNull(element);
        continue;
      }
      if (_inspects && executable && _localWatch(element, init)) continue;
      if (element.isLate) throw const _OutsideSlice();
      if (executable &&
          init is InstanceCreationExpression &&
          _localBytes(element, init)) {
        continue;
      }
      if (sources.foreign != null &&
          ((_inspects || !executable) && _bindPointer(element, init) ||
              _inspects && _linkLocal(element, init))) {
        continue;
      }
      if (_inspects && _localUnits(element, init)) continue;
      final original = _kind(init);
      // A command argument is a borrowed word. Naming it does not turn it
      // into a heap String. Keep the same restricted consumers as args[i].
      if (original == _Value.argument &&
          element.isFinal &&
          element.type.isDartCoreString &&
          !_cells.containsKey(element)) {
        _bind(element, _Value.argument, _expression(init));
        continue;
      }
      if (_inspects && _representable(original)) {
        final arg = _evaluated(init, element.type);
        _initialize(element, arg.kind, arg.value);
        continue;
      }
      final kind = original == _Value.record && element.type.isDartCoreObject
          ? _shapes(init, original)
          : original;
      final shared = kind == _Value.managed;
      if (kind == null ||
          (shared
              ? !this.element.library.typeSystem.isSubtypeOf(
                  init.staticType!,
                  element.type,
                )
              : !_assignable(element.type, kind))) {
        throw const _OutsideSlice();
      }
      final value = _represented(
        init,
        _expression(init, passing: shared),
        kind,
      );
      _initialize(element, kind, value);
    }
  }

  void _declareNull(VariableElement element) {
    if (element.isLate ||
        !this.element.library.typeSystem.isSubtypeOf(
          this.element.library.typeProvider.nullType,
          element.type,
        )) {
      throw const _OutsideSlice();
    }
    final kind =
        objects.closed(element.type) ??
        ((_inspects || _managed) && _valueType(element.type) != null
            ? _Value.managed
            : null);
    if (kind == null) throw const _OutsideSlice();
    _initialize(element, kind, _define(NullLiteral()));
  }

  /// Binds [v] to its first [value], in the word it keeps.
  void _initialize(VariableElement v, _Kind kind, ValueId value) {
    final stored = _storage(v, kind);
    final word = _convert(value, kind, stored);
    if (_cells.containsKey(v)) {
      // A nested function knows only the declared type of what it captures.
      if ((_breakable?.repeats ?? false) ||
          kind == _Value.aggregate ||
          stored is _Shapes) {
        throw const _OutsideSlice();
      }
      _writeCaptured(v, word);
    }
    _bind(v, stored, word);
  }

  ValueId _readCaptured(Element v) {
    final (:area, :slot, :heap) = _cells[v]!;
    return _define(
      heap
          ? ReadField(area, slot, reference: _heapCell(v as VariableElement))
          : ReadCell(area, slot),
    );
  }

  void _writeCaptured(VariableElement v, ValueId word) {
    final (:area, :slot, :heap) = _cells[v]!;
    _define(
      heap
          ? WriteField(area, slot, word, reference: _heapCell(v))
          : WriteCell(area, slot, word),
    );
  }

  /// An assignment expression yields the right operand. Only the binding
  /// itself uses the representation common to all the variable's writes.
  ValueId _assignLocal(VariableElement v, Expression rhs) {
    final stored = _kinds[v]!;
    if (stored == _Value.aggregate ||
        stored == _Value.nativeAddress ||
        stored == _Value.nativeLibrary) {
      if (_cells.containsKey(v) ||
          _kind(rhs) != stored ||
          !element.library.typeSystem.isSubtypeOf(rhs.staticType!, v.type)) {
        throw const _OutsideSlice();
      }
      return _locals[v] = _expression(rhs);
    }
    if (stored is! _ListOf && !_representable(stored)) {
      throw const _OutsideSlice();
    }
    final (result: value, checked: arg) = _incoming(rhs, v.type);
    // Open code has only the initial representation and cannot widen it.
    if (!_inspects &&
        (_joinKinds(stored, arg.kind) != stored ||
            !element.library.typeSystem.isSubtypeOf(rhs.staticType!, v.type))) {
      throw const _OutsideSlice();
    }
    final word = _convert(arg.value, arg.kind, stored);
    if (_cells.containsKey(v)) {
      _writeCaptured(v, word);
    } else {
      if (_retained?.contains(v) ?? false) _define(KeepAlive(_locals[v]!));
      _locals[v] = word;
    }
    return value;
  }

  ValueId _localUpdate(
    CompoundAssignmentExpression node,
    String op, [
    Expression? rhs,
  ]) {
    final v = node.writeElement as VariableElement;
    if (op == '=') return _assignLocal(v, rhs!);
    if (!_int(v.type) ||
        _kinds[v] != _Value.integer ||
        rhs != null && _kind(rhs) != _Value.integer) {
      throw const _OutsideSlice();
    }
    final captured = _cells.containsKey(v);
    final old = captured ? _readCaptured(v) : _locals[v]!;
    if (op == '??=') return old;
    final right = rhs == null ? _define(IntLiteral(1)) : _expression(rhs);
    final value = _integerOp(
      switch (op) {
        '++' => '+',
        '--' => '-',
        _ => op.substring(0, op.length - 1),
      },
      old,
      right,
    );
    if (captured) {
      _writeCaptured(v, value);
    } else {
      _locals[v] = value;
    }
    return node is PostfixExpression ? old : value;
  }

  ValueId _local(Expression node, Element v) {
    final word = _cells.containsKey(v) ? _readCaptured(v) : _locals[v]!;
    return _kinds[v] == _Value.managed
        ? _convert(word, _Value.managed, _kind(node)!)
        : word;
  }

  _Value? _returned(ExecutableElement e) => _resultKind(e, closed: _inspects);

  ValueId _assign(SetterElement setter, Expression expression) {
    final type = setter.formalParameters.single.type;
    final (result: value, checked: arg) = _incoming(expression, type);
    final word = _parameter(type, arg);
    _staticCall(setter, [word.kind], [word.value]);
    return value;
  }
}

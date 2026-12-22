part of '../dartc_frontend.dart';

extension on _Builder {
  bool _bound(Element variable) =>
      _cells.containsKey(variable) || _locals.containsKey(variable);

  /// A variable written after its declaration must admit every value of its
  /// declared type, even if the initializer has a narrower domain. So must a
  /// captured one, since a closure knows only the declared type.
  _Kind _storage(VariableElement v, _Kind initial) {
    if (_cells[v] case final cell?) {
      // The process arguments have the type of a list but not its layout.
      if (initial == _Value.stringList) {
        at = closures.plan(routine).uses[v];
        throw const _OutsideSlice();
      }
      return cell.kind;
    }
    if (v.isLate) return initial;
    if (!closures.plan(routine).writes.containsKey(v)) return initial;
    return _declared(v.type) ?? (throw const _OutsideSlice());
  }

  void _declare(VariableDeclarationList variables) {
    // A self-closing listener is bound by its single assignment below.
    if (variables.isLate &&
        variables.isFinal &&
        executable &&
        variables.variables.every(
          (v) =>
              v.initializer == null &&
              _ffi(v.declaredFragment?.element.type, 'NativeCallable'),
        )) {
      return;
    }
    for (final variable in variables.variables) {
      final v = variable.declaredFragment!.element;
      final init = variable.initializer;
      if (init != null && executable && _localWatch(v, init)) continue;
      if (init == null || v.isLate) {
        _declareEmpty(v);
        continue;
      }

      if (executable &&
          init is InstanceCreationExpression &&
          _localBytes(v, init)) {
        continue;
      }
      if (sources.foreign != null &&
          (_bindPointer(v, init) || executable && _linkLocal(v, init))) {
        continue;
      }
      _initialize(v, _evaluated(init, v.type));
    }
  }

  /// Without an initializer a variable is null, or the program assigns it
  /// before each read.
  void _declareEmpty(VariableElement v) {
    final kind = _declared(v.type);
    if (kind == null) throw const _OutsideSlice();
    if (v.isLate) return _initialize(v, _zero(_Late(kind)));
    _initialize(v, library.typeSystem.isNullable(v.type) ? _null : _zero(kind));
  }

  /// Binds [v] to its first [value], in the words it keeps.
  void _initialize(VariableElement v, _Typed value) {
    final stored = _as(value, _storage(v, value.kind));
    if (_cells.containsKey(v)) {
      // Each iteration would bind the variable to a fresh cell.
      if (_breakable?.repeats ?? false) throw const _OutsideSlice();
      _writeCell(v, stored);
      _retain(v, stored.kind);
    } else {
      _bind(v, stored);
    }
  }

  void _bind(VariableElement v, _Typed value) {
    _locals[v] = value;
    _retain(v, value.kind);
  }

  void _retain(VariableElement v, _Kind kind) {
    if ((kind is _Instances || kind == _Value.managed) &&
        objects.includesFinalizable(v.type)) {
      (_retained ??= []).add(v);
    }
  }

  _Typed _readVariable(Element v) {
    if (v is! LocalVariableElement ||
        !v.isLate ||
        _locals[v]?.kind == _Value.watch) {
      return _loadLocal(v);
    }
    final slot = _localSlot(v), init = slot.initializer;
    return _readLate(
      slot,
      init == null
          ? const []
          : [
              ...{..._modified(init), if (!_cells.containsKey(v)) v},
            ],
    );
  }

  _Typed _loadLocal(Element v) {
    if (_locals[v] case final value?) return value;
    final (:kind, :area, :slot, :heap) = _cells[v]!;
    return _Typed(kind, [
      for (final (i, lane) in kind.lanes.indexed)
        _define(
          heap
              ? ReadField(area, slot + i, reference: lane.traced)
              : ReadCell(area, slot + i),
        ),
    ]);
  }

  void _writeCell(Element v, _Typed value) {
    final (:kind, :area, :slot, :heap) = _cells[v]!;
    for (final (i, lane) in kind.lanes.indexed) {
      final word = value.lanes[i];
      _define(
        heap
            ? WriteField(area, slot + i, word, reference: lane.traced)
            : WriteCell(area, slot + i, word),
      );
    }
  }

  _Place _variablePlace(VariableElement variable) {
    final v = _shared(variable);
    return _Place(
      variable.type,
      () => _readVariable(v),
      v is LocalVariableElement && v.isLate
          ? (value) => _writeLate(_localSlot(v), value)
          : (value) => _storeLocal(v, value),
    );
  }

  void _storeLocal(Element v, _Typed value) {
    if (_cells[v] case final cell?) {
      _writeCell(v, _as(value, cell.kind));
      return;
    }
    final old = _locals[v]!;
    if (_retained?.contains(v) ?? false) _define(KeepAlive(old.word));
    _locals[v] = _as(value, old.kind);
  }
}

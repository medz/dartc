part of '../dartc_frontend.dart';

extension on _Builder {
  /// A variable written after its declaration must admit every value of its
  /// declared type, even if the initializer has a narrower domain. So must a
  /// shared one, since a closure knows only the declared type.
  _Kind _storage(VariableElement v, _Kind initial) {
    if (v.isLate) return initial;
    if (!closures.boxed.contains(v) &&
        !closures.plan(routine.element).writes.containsKey(v)) {
      return initial;
    }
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

  /// Binds [v] to its first [value], in the words it keeps. A shared variable
  /// is a new one each time.
  void _initialize(VariableElement v, _Typed value) {
    final stored = _as(value, _storage(v, value.kind));
    _bind(v, closures.boxed.contains(v) ? _boxed(stored) : stored);
  }

  /// The collector does not look for objects in what a frame holds.
  InstanceStorage _storageFor(List<Lane> lanes) =>
      lanes.any((lane) => lane.traced) ? .heap : .unlessEscaping;

  _Typed _boxed(_Typed value) {
    final kind = value.kind;
    final box = _define(
      NewInstance(
        closures.box(kind),
        kind.lanes.length,
        storage: _storageFor(kind.lanes),
      ),
    );
    final result = _Typed.of(_Box(kind), box);
    _writeBox(result, value);
    return result;
  }

  void _bind(VariableElement v, _Typed value) {
    _locals[v] = value;
    _retain(v, value.kind);
  }

  void _retain(VariableElement v, _Kind kind) {
    if (kind case _Box(:final held)) return _retain(v, held);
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
              ...{..._modified(init), if (_locals[v]!.kind is! _Box) v},
            ],
    );
  }

  _Typed _loadLocal(Element v) => switch (_locals[v]!) {
    _Typed(kind: _Box(:final held), :final word) => _inFields(word, held, 0),
    final value => value,
  };

  void _writeBox(_Typed box, _Typed value) {
    for (final (i, lane) in value.kind.lanes.indexed) {
      _define(WriteField(box.word, i, value.lanes[i], reference: lane.traced));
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
    final old = _locals[v]!;
    if (old.kind case _Box(:final held)) {
      return _writeBox(old, _as(value, held));
    }
    if (_retained?.contains(v) ?? false) _define(KeepAlive(old.word));
    _locals[v] = _as(value, old.kind);
  }
}

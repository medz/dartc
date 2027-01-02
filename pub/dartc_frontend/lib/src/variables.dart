part of '../dartc_frontend.dart';

extension on _Builder {
  /// A variable written after its declaration must admit every value of its
  /// declared type, even if the initializer has a narrower domain. So must a
  /// shared one, since a closure knows only the declared type.
  _Kind _storage(VariableElement v, _Kind initial) {
    if (v.isLate) return initial;
    if (!closures.boxed.contains(v) &&
        !closures.plan(declaring).writes.containsKey(v)) {
      return initial;
    }
    return _keptKind(v);
  }

  /// What holds every value of [v]. All closures of a function share theirs,
  /// whatever its type arguments are.
  _Kind _keptKind(VariableElement v) {
    final isBoxed = closures.boxed.contains(v);
    final kind = isBoxed
        ? sources._declared(scope.resolveShared(v.type))
        : _declared(v.type);
    if (kind == null) throw const _OutsideSlice();
    return isBoxed ? _Lanes.within(kind) : kind;
  }

  /// Declares the variables of [node].
  void _declare(Node node) {
    final tree = source.tree;
    final isConstant = tree.modifiersAt(tree.leftPlace(node), 0).has(.isConst);
    for (final variable in source.all(tree.rightPlace(node))) {
      final v = source.variableAt(variable), init = source.right(variable);
      if (init.isNone || v.isLate) {
        _declareEmpty(v);
        continue;
      }
      _initialize(
        v,
        isConstant
            ? _constant(source.constant(init)).typed(scope.resolve(v.type))
            : _incoming(
                init,
                v.type,
                takesViews:
                    _isView(v.type) &&
                    !objects.includesFinalizable(v.type) &&
                    _isOnlyPlace(v),
              ).checked,
      );
    }
  }

  /// Without an initializer a variable is null, or the program assigns it
  /// before each read.
  void _declareEmpty(VariableElement v) {
    final kind = _keptKind(v);
    if (v.isLate) return _initialize(v, _zero(_Late(kind)));
    _initialize(v, model.isNullable(v.type) ? _null : _zero(kind));
  }

  /// Binds [v] to its first [value], in the words it keeps. A shared variable
  /// is a new one each time.
  void _initialize(VariableElement v, _Typed value) {
    var stored = _as(value, _storage(v, value.kind));
    // What is known of this value does not hold for the next one.
    if (closures.plan(declaring).writes.containsKey(v)) {
      stored = _Typed(stored.kind, stored.lanes);
    }
    _bind(v, closures.boxed.contains(v) ? _boxed(stored) : stored);
  }

  _Typed _boxed(_Typed value) {
    value = _as(value, _Lanes.within(value.kind));
    final kind = value.kind;
    final box = _define(
      NewInstance(
        closures.box(kind),
        kind.lanes.length,
        storage: .unlessEscaping,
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
    if (v is! LocalVariableElement || !v.isLate) return _loadLocal(v);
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

  void _writeBox(_Typed box, _Typed value) => _toFields(box.word, 0, value);

  _Place _variablePlace(VariableElement v) {
    return _Place(
      v.type,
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
    _locals[v] = _Typed(old.kind, _as(value, old.kind).lanes);
  }
}

part of '../dartc_frontend.dart';

/// Function values: the code that an expression names, with its context.
extension on _Builder {
  _Closures get closures => sources._closures;

  ValueId _newContext(_CapturePlan plan) {
    if (plan.traced) {
      return _define(
        NewInstance(closures.environment(plan), plan.size, storage: .heap),
      );
    }
    // One activation of main owns the scalar slots. A native listener
    // may still need them when main's stack frame has gone away.
    if (plan.owner == sources.entry && plan.native) {
      return _define(StaticCall(callbackStorage, []));
    }
    return _define(NewCells(plan.size));
  }

  void _contexts(List<_Typed> parameters) {
    if (element is LocalFunctionElement) {
      final plan = closures.plan(routine.outer);
      final callback = _callback;
      if (callback == null) {
        _enclosingContext = parameters.first.word;
      } else if (plan.slots.isNotEmpty) {
        _enclosingContext = plan.traced
            ? _define(
                StaticCall(callbackContext, [
                  _literal(callback.slot),
                ], signature: const CallSignature(returnsReference: true)),
              )
            : _define(StaticCall(callbackStorage, []));
      }
      if (_enclosingContext case final area?) _bindContext(plan, area);
    }
    final plan = closures.plan(routine);
    if (_result is _Functions) {
      final index = element.formalParameters.length + routine.offset;
      _context = parameters[index].word;
    } else if (plan.slots.isNotEmpty) {
      _context = _newContext(plan);
    }
    if (_context case final area?) _bindContext(plan, area);
  }

  void _bindContext(_CapturePlan plan, ValueId area) {
    for (final MapEntry(key: v, value: (:kind, :slot)) in plan.slots.entries) {
      if (kind == null) {
        at = plan.uses[v];
        throw const _OutsideSlice();
      }
      _cells[v] = (kind: kind, area: area, slot: slot, heap: plan.traced);
    }
  }

  _Typed _functionValue(Expression node) {
    switch (node) {
      case ConstructorReference(:final constructorName):
        final e = constructorName.element;
        final alias = constructorName.type.type?.alias?.element;
        if (e == null ||
            !e.isGenerative ||
            e.enclosingElement.typeParameters.isNotEmpty ||
            alias?.typeParameters.isNotEmpty == true ||
            !_directConstructor(constructorName)) {
          throw const _OutsideSlice();
        }
        return _code(_Routine(e.baseElement));
      case FunctionExpression(:final declaredFragment?):
        final e = declaredFragment.element;
        if (e is! LocalFunctionElement) throw const _OutsideSlice();
        return _closure(e, _context);
    }
    final (source, member) = _selection(node);
    return switch (member.element) {
      // Siblings and recursive calls share the enclosing activation.
      // A native entry recovers it from registration instead of an argument.
      final LocalFunctionElement e when _sibling(e) => _closure(
        e,
        _enclosingContext,
      ),
      final LocalFunctionElement e when _localOwner(e) == element => _closure(
        e,
        _context,
      ),
      final TopLevelFunctionElement e when _directReceiver(source) => _code(
        _Routine(e),
      ),
      _ => throw const _OutsideSlice(),
    };
  }

  /// A function without a context. The target alone identifies it.
  _Typed _code(_Routine e) =>
      .of(_Functions([closures.target(e)]), _literal(0));

  _Typed _closure(LocalFunctionElement e, ValueId? context) {
    if (!closures.literals.containsKey(e)) throw const _OutsideSlice();
    if (e.typeParameters.isNotEmpty) throw const _OutsideSlice();
    final target = closures.target(_Routine(e, routine.types));
    return .of(_Functions([target]), context ?? _literal(0));
  }

  bool _sibling(LocalFunctionElement target) =>
      element is LocalFunctionElement &&
      _localOwner(target) == _localOwner(element as LocalFunctionElement);

  /// A method read from its receiver, which becomes its context.
  _Typed _extracted(_Typed receiver, Expression? source, MethodElement method) {
    final kind = receiver.kind;
    if (kind is! _Instances ||
        kind.nullable ||
        kind.types.isNotEmpty ||
        method.typeParameters.isNotEmpty) {
      throw const _OutsideSlice();
    }
    _Target target(_Class c) => switch (c.member(
      _message(.method, method.name!),
      after: _after(source),
    )) {
      final member? => closures.target(member.routine, c),
      null => throw const _OutsideSlice(),
    };

    final result = _functions(kind.classes.map(target));
    if (result.targets.length == 1) return receiver.as(result);
    return _selectTarget(
      kind.classes,
      receiver.word,
      (c) => c.tag,
      (c) => .of(result, _pack(target(c), receiver.word)),
    );
  }

  /// [value] where any of the targets of [to] can stand.
  _Typed _asFunction(_Typed value, _Functions from, _Functions to) {
    if (to.targets.isEmpty) return value;
    if (!from.targets.every(to.targets.contains)) throw const _OutsideSlice();
    return from.targets.length == 1 && to.targets.length > 1
        ? .of(to, _pack(from.targets.single, value.word))
        : value.as(to);
  }

  /// A packed closure traces its receiver or heap environment. Only raw
  /// frame addresses can stay in an untraced, frame-local wrapper.
  ValueId _pack(_Target target, ValueId context) {
    final traced = _contextKind(target)?.lanes.single.traced ?? false;
    if (traced) sources.layouts[target.tag] = const (strong: [0], weak: null);
    final object = _define(
      NewInstance(target.tag, 1, storage: traced ? .heap : .frame),
    );
    _define(WriteField(object, 0, context, reference: traced));
    return object;
  }

  _Typed _selectTarget<T>(
    List<T> choices,
    ValueId value,
    int Function(T) tag,
    _Typed Function(T) emit,
  ) => _selectByTag(
    choices.length,
    () => _define(ClassTag(value)),
    (i) => tag(choices[i]),
    (lo, hi) => lo + 1 == hi ? emit(choices[lo]) : null,
  );

  ValueId _functionEquals(
    _Functions a,
    ValueId left,
    _Functions b,
    ValueId right,
  ) {
    if (a.targets.isEmpty || b.targets.isEmpty) throw const _OutsideSlice();
    if (!a.targets.any(b.targets.contains)) return _literal(0);
    ValueId context(_Functions k, ValueId v) =>
        k.targets.length == 1 ? v : _define(ReadField(v, 0));
    ValueId tag(_Functions k, ValueId v) => k.targets.length == 1
        ? _literal(k.targets.single.tag)
        : _define(ClassTag(v));
    final same = _define(WordEquals(context(a, left), context(b, right)));
    if (a.targets.length == 1 && b.targets.length == 1) return same;
    return _define(
      IntMultiply(same, _define(WordEquals(tag(a, left), tag(b, right)))),
    );
  }
}

part of '../dartc_frontend.dart';

/// That no object of the program has a type argument below [limit] for which
/// a value of the type [own] would not have the [type], which names that
/// argument as [variable].
base class _Claim(
  final TypeParameterElement variable,
  final DartType limit,
  final DartType own,
  final DartType type,
) {
  @override
  bool operator ==(Object other) =>
      other is _Claim &&
      other.variable == variable &&
      other.limit == limit &&
      other.own == own &&
      other.type == type;

  @override
  int get hashCode => Object.hash(variable, limit, own, type);

  /// Whether this still holds where an object has the [argument].
  bool allows(DartType argument) =>
      !limit.model.isSubtypeOf(argument.least, limit) || admits(argument);

  /// As [allows] for an [argument] below the [limit].
  bool admits(DartType argument) =>
      !argument.isOpen &&
      own.model.isSubtypeOf(own, substitute(type, [variable], [argument]));
}

/// A claim that code relies on. The code leaves out the check that a covariant
/// parameter needs, and is built again if an object denies it.
final class _Assumption(
  super.variable,
  super.limit,
  super.own,
  super.type,

  /// Where it is among those of all variables.
  final (int, int) place,
) extends _Claim {
  final users = <_Unit>{};
  bool holds = true;
}

/// What the objects of the program have for their type arguments.
final class _Arguments(final LibraryMir sources) {
  this {
    for (final core in [model.stringType, model.intType, model.doubleType]) {
      declare(core);
    }
  }

  Model get model => sources.model;

  /// What stands for a type parameter in shared code, which can become an
  /// argument of any class.
  final _shared = <DartType>{};
  final _sharedList = <DartType>[];

  /// What the declarations of the created classes say themselves.
  final _declared = <TypeParameterElement, Set<DartType>>{};

  final _assumptions = <_Claim, _Assumption>{};

  /// By the parameter that they are about.
  final _about = <TypeParameterElement, List<_Assumption>>{};

  /// By their limit.
  final _limited = <DartType, List<_Assumption>>{};

  /// The types below each limit among the first `count` of [_sharedList].
  final _below = <DartType, ({int count, List<DartType> types})>{};

  /// Whether [unit] can rely on the described [_Assumption].
  bool assume(
    _Unit unit,
    TypeParameterElement variable,
    DartType limit,
    DartType own,
    DartType type,
  ) {
    if (sources.isSeparate) return false;
    final claim = _Claim(variable, limit, own, type);
    final assumption = _assumptions[claim] ??= _assume(claim);
    if (assumption.holds) assumption.users.add(unit);
    return assumption.holds;
  }

  List<DartType> _sharedBelow(DartType limit) {
    final last = _below[limit] ?? (count: 0, types: const <DartType>[]);
    if (last.count == _sharedList.length) return last.types;
    final types = last.types.isEmpty ? <DartType>[] : last.types;
    for (var i = last.count; i < _sharedList.length; i++) {
      final t = _sharedList[i];
      if (model.isSubtypeOf(t.least, limit)) types.add(t);
    }
    _below[limit] = (count: _sharedList.length, types: types);
    return types;
  }

  _Assumption _assume(_Claim claim) {
    final _Claim(:variable, :limit, :own, :type) = claim;
    final about = _about[variable] ??= [];
    final result = _Assumption(variable, limit, own, type, (
      _order[variable] ??= _order.length,
      _count++,
    ));
    result.holds =
        _sharedBelow(limit).every(result.admits) &&
        (_declared[variable] ?? const <DartType>{}).every(result.allows);
    if (result.holds) {
      about.add(result);
      (_limited[limit] ??= []).add(result);
    }
    return result;
  }

  final _order = <TypeParameterElement, int>{};
  var _count = 0;

  /// Takes note of what [types] stand for in shared code.
  void share(Iterable<DartType> types) {
    for (final t in types) {
      if (isExact(t) || _isVariable(t)) continue;
      final facts = t;
      if (!_shared.add(facts)) continue;
      _sharedList.add(facts);
      _deny([
        for (final MapEntry(key: limit, value: about) in _limited.entries)
          if (model.isSubtypeOf(facts.least, limit))
            for (final a in about)
              if (a.holds && !a.admits(facts)) a,
      ]);
    }
  }

  /// Takes note of the arguments that an object of [type] has.
  void declare(InterfaceType type) {
    for (final t in [type, ...type.allSupertypes]) {
      for (final (i, argument) in t.typeArguments.indexed) {
        final variable = t.element.typeParameters[i];
        if (_isVariable(argument)) continue;
        final facts = argument;
        if (!(_declared[variable] ??= {}).add(facts)) continue;
        _deny([
          for (final a in _about[variable] ?? const <_Assumption>[])
            if (a.holds && !a.allows(facts)) a,
        ]);
      }
    }
  }

  static bool _isVariable(DartType type) =>
      type is TypeParameterType && !type.isNullable;

  /// Has what relies on [assumptions] built again.
  void _deny(List<_Assumption> assumptions) {
    if (assumptions.isEmpty) return;
    assumptions.sort((a, b) {
      final (about, nth) = a.place;
      final (other, last) = b.place;
      return about == other ? nth - last : about - other;
    });
    for (final a in assumptions) {
      a.holds = false;
      sources._rebuild(a.users);
      a.users.clear();
      _about[a.variable]!.remove(a);
      _limited[a.limit]!.remove(a);
    }
  }
}

extension on _Builder {
  /// Whether the [args] have what the parameters of each member require that
  /// the call can reach, though the static type of [receiver] can hide the
  /// type arguments that it has.
  /// [Covariance](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13360-L13374)
  bool _isProven(_Typed receiver, _Message message, List<_Argument> args) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final type = receiver.type;
    if (args.isEmpty || type is! InterfaceType || type.isOpen) return false;
    final e = type.element.getInterfaceMember(
      from,
      name,
      isSetter: access == .setter,
    );
    if (e == null || e is GetterElement) return false;
    // A FutureOr has the members of Object, but no class above it.
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement);
    final slots = _argumentSlots(e, args.map((a) => a.name));
    if (owner == null || slots == null) return false;
    bool fits(int i, _Typed value) {
      final type = substitute(
        e.formalParameters[i].type,
        e.typeParameters,
        types,
      );
      return _proves(
            value,
            substitute(type, owner.element.typeParameters, owner.typeArguments),
          ) &&
          _isTaken(value, type, owner);
    }

    for (var i = 0; i < slots.length; i++) {
      if (slots[i] case final slot? when !fits(i, args[slot].value)) {
        return false;
      }
    }
    return true;
  }

  /// Whether [value], which has the [type] that a member of [owner] requires,
  /// has it for all type arguments that the object can have.
  bool _isTaken(_Typed value, DartType type, InterfaceType owner) {
    final named = type.variables;
    if (named.isEmpty) return true;
    final own =
        _coreType(value.kind) ??
        (_admitsNull(value.kind) || value.type == null
            ? value.type
            : model.promoteToNonNull(value.type!));
    if (named.length > 1 || own == null || own.isOpen) return false;
    final i = owner.element.typeParameters.indexOf(named.single);
    return i >= 0 &&
        sources._arguments.assume(
          _unit,
          named.single,
          owner.typeArguments[i],
          own,
          type,
        );
  }

  /// Calls [member] of [receiver], which is [target] or, for a [name] alone,
  /// implicit. The static type of that says that this gives a value of the
  /// [type], but the object can have narrower type arguments. Where the
  /// [declared] type has them for the parameters of a function, only a test
  /// tells.
  _Typed _sendTo(
    ExecutableElement member,
    _Typed receiver,
    _Message message,
    List<_Argument> args,
    DartType type,
    DartType declared, {
    Node? target,
    Node? name,
    _SuperOf? after,
  }) {
    final seen = _seen(receiver, type, member, declared);
    final value = _send(
      receiver,
      message,
      args,
      seen,
      after: after ?? _after(target),
    );
    // Most members give the same type for all objects.
    final node = target ?? name;
    return identical(seen, type) || node != null && node == _callee
        ? value
        : _checked(type, value);
  }
}

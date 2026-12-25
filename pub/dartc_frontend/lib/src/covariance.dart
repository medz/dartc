part of '../dartc_frontend.dart';

/// That no object of the program has a type argument below [limit] for which
/// a value of the type [own] would not have the [type], which names that
/// argument as [variable]. Code that relies on it leaves out the check that a
/// covariant parameter needs, and is built again if an object denies it.
final class _Assumption(
  final TypeParameterElement variable,
  final DartType limit,
  final DartType own,
  final DartType type,

  /// Where it is among those of all variables.
  final (int, int) place,
) {
  final users = <_Unit>{};
  bool holds = true;

  /// Whether this still holds where an object has the [argument].
  bool allows(_Facts argument) =>
      !variable.library!.typeSystem.isBelow(argument.least, limit) ||
      admits(argument);

  /// As [allows] for an [argument] below the [limit].
  bool admits(_Facts argument) =>
      !argument.isOpen &&
      variable.library!.typeSystem.isBelow(
        own,
        substitute(type, [variable], [argument.type]),
      );
}

/// What the objects of the program have for their type arguments.
final class _Arguments(final LibraryMir sources) {
  this {
    final provider = sources._provider;
    for (final core in [
      provider.stringType,
      provider.intType,
      provider.doubleType,
    ]) {
      declare(core);
    }
  }

  late final _types = _Types.of(sources._system);

  /// What stands for a type parameter in shared code, which can become an
  /// argument of any class.
  final _shared = <_Facts>{};
  final _sharedList = <_Facts>[];

  /// What the declarations of the created classes say themselves.
  final _declared = <TypeParameterElement, Set<_Facts>>{};

  final _assumptions =
      <(TypeParameterElement, _Facts, _Facts, _Facts), _Assumption>{};

  /// By the parameter that they are about.
  final _about = <TypeParameterElement, List<_Assumption>>{};

  /// By their limit.
  final _limited = <_Facts, List<_Assumption>>{};

  /// The types below each limit among the first `count` of [_sharedList].
  final _below = <_Facts, ({int count, List<_Facts> types})>{};

  /// Whether [unit] can rely on the described [_Assumption].
  bool assume(
    _Unit unit,
    TypeParameterElement variable,
    DartType limit,
    DartType own,
    DartType type,
  ) {
    final key = (variable, _types.at(limit), _types.at(own), _types.at(type));
    final assumption = _assumptions[key] ??= _assume(key);
    if (assumption.holds) assumption.users.add(unit);
    return assumption.holds;
  }

  List<_Facts> _sharedBelow(_Facts limit) {
    final last = _below[limit] ?? (count: 0, types: const <_Facts>[]);
    if (last.count == _sharedList.length) return last.types;
    final types = last.types.isEmpty ? <_Facts>[] : last.types;
    for (var i = last.count; i < _sharedList.length; i++) {
      final t = _sharedList[i];
      if (_types.system.isSubtypeOf(t.least, limit.type)) types.add(t);
    }
    _below[limit] = (count: _sharedList.length, types: types);
    return types;
  }

  _Assumption _assume((TypeParameterElement, _Facts, _Facts, _Facts) key) {
    final (variable, limit, own, type) = key;
    final about = _about[variable] ??= [];
    final result = _Assumption(variable, limit.type, own.type, type.type, (
      _order[variable] ??= _order.length,
      _count++,
    ));
    result.holds =
        _sharedBelow(limit).every(result.admits) &&
        (_declared[variable] ?? const <_Facts>{}).every(result.allows);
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
      if (_isExact(t) || _isVariable(t)) continue;
      final facts = _types.at(t);
      if (!_shared.add(facts)) continue;
      _sharedList.add(facts);
      _deny([
        for (final MapEntry(key: limit, value: about) in _limited.entries)
          if (_types.system.isSubtypeOf(facts.least, limit.type))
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
        final facts = _types.at(argument);
        if (!(_declared[variable] ??= {}).add(facts)) continue;
        _deny([
          for (final a in _about[variable] ?? const <_Assumption>[])
            if (a.holds && !a.allows(facts)) a,
        ]);
      }
    }
  }

  static bool _isVariable(DartType type) =>
      type is TypeParameterType && type.nullabilitySuffix == .none;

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
      _limited[_types.at(a.limit)]!.remove(a);
    }
  }
}

extension on _Builder {
  /// Whether the [args] have what the parameters of each member require that
  /// the call can reach, though the static type of [receiver] can hide the
  /// type arguments that it has.
  /// [Covariance](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13358-L13372)
  bool _isProven(_Typed receiver, _Message message, List<_Argument> args) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final type = receiver.type;
    if (args.isEmpty || type is! InterfaceType || _isOpen(type)) return false;
    final e = type.element
        .getInterfaceMember(
          .forLibrary(from, access == .setter ? '$name=' : name),
        )
        ?.baseElement;
    if (e == null || e is GetterElement) return false;
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement)!;
    final slots = _argumentSlots(e, args.map((a) => a.name));
    if (slots == null) return false;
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

    return slots.indexed.every(
      (s) => s.$2 == null || fits(s.$1, args[s.$2!].value),
    );
  }

  /// Whether [value], which has the [type] that a member of [owner] requires,
  /// has it for all type arguments that the object can have.
  bool _isTaken(_Typed value, DartType type, InterfaceType owner) {
    final named = variablesOf(type), system = library.typeSystem;
    if (named.isEmpty) return true;
    final own =
        _coreType(value.kind) ??
        (_admitsNull(value.kind) || value.type == null
            ? value.type
            : system.promoteToNonNull(value.type!));
    if (named.length > 1 || own == null || _isOpen(own)) return false;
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
}
